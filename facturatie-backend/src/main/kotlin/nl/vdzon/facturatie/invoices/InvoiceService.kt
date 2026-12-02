package nl.vdzon.facturatie.invoices

import nl.vdzon.facturatie.bank.BankCredit
import nl.vdzon.facturatie.bank.BankGateway
import nl.vdzon.facturatie.company.Company
import nl.vdzon.facturatie.company.CompanyRepository
import nl.vdzon.facturatie.config.AppSecrets
import nl.vdzon.facturatie.contacts.ContactRepository
import org.slf4j.LoggerFactory
import org.springframework.http.HttpStatus
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.stereotype.Service
import org.springframework.web.server.ResponseStatusException
import java.io.ByteArrayOutputStream
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId
import java.util.UUID
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

@Service
class InvoiceService(
    private val repository: InvoiceRepository,
    private val companies: CompanyRepository,
    private val contacts: ContactRepository,
    private val bank: BankGateway,
    private val secrets: AppSecrets,
    private val jdbc: JdbcTemplate,
) {
    private val logger = LoggerFactory.getLogger(javaClass)
    private fun today() = LocalDate.now(ZoneId.of("Europe/Amsterdam"))
    private fun notFound() = ResponseStatusException(HttpStatus.NOT_FOUND, "Factuur niet gevonden")

    fun get(owner: String, id: String): Invoice = repository.find(owner, id) ?: throw notFound()

    // --- Lijst en betaalstatus -------------------------------------------------------------

    /**
     * Alle facturen met betaalstatus. Open facturen worden vergeleken met de bijschrijvingen uit
     * robberts-assistent; een zekere match (factuurnummer + bedrag) wordt meteen als betaald
     * vastgelegd, met de datum van de bijschrijving.
     */
    fun list(owner: String): InvoiceListResponse {
        var invoices = repository.list(owner)
        val open = invoices.filter { it.definitive && it.paidOn == null && it.totalIncl.signum() > 0 }
        var matches = emptyMap<String, MatchResult>()
        var warning: String? = null
        var from: String? = null
        var credits = emptyList<BankCredit>()
        val iban = companies.find(owner).paymentIban
        // Ook voor al betaalde facturen halen we de bijschrijvingen op, om de betaling te kunnen tonen.
        val relevant = open + invoices.filter { it.paidTransactionId.isNotBlank() }
        if (relevant.isNotEmpty()) {
            if (!secrets.bankConfigured) warning = "De bankkoppeling is niet ingesteld; betalingen worden niet automatisch herkend."
            else if (iban.isBlank()) warning = "Kies bij Instellingen de rekening waarop je facturen betaald worden; tot die tijd worden betalingen niet automatisch herkend."
            else try {
                credits = bank.credits(iban, relevant.minOf { it.date }.toString())
                from = credits.minOfOrNull { it.date }
                matches = InvoiceMatcher.match(open, credits, invoices.flatMap { it.transactionIds }.toSet())
                val paid = matches.filterValues { it.paidBy.isNotEmpty() }
                paid.forEach { (id, match) ->
                    val invoice = open.first { it.id == id }
                    repository.save(invoice.copy(paidOn = LocalDate.parse(match.paidBy.maxOf { it.date }), paidSource = "BANK",
                        paidTransactionId = match.paidBy.joinToString(",") { it.id }.take(1000), paidNote = match.reason))
                }
                if (paid.isNotEmpty()) invoices = repository.list(owner)
                if (credits.isEmpty()) warning = "Er zijn geen bijschrijvingen bekend op rekening $iban. Controleer of deze rekening in Robberts assistent gekoppeld is."
            } catch (ex: Exception) {
                logger.warn("Bijschrijvingen ophalen mislukt: {}", ex.message)
                warning = "Bijschrijvingen ophalen bij Robberts assistent is mislukt; de betaalstatus kan verouderd zijn."
            }
            // Zonder open facturen is er niets te waarschuwen.
            if (open.isEmpty()) warning = null
        }
        val views = views(invoices, matches, credits, companies.find(owner))
        return InvoiceListResponse(views, views.map { it.invoice.date.year }.distinct().sortedDescending(),
            views.filter { it.late }, warning, from)
    }

    private fun candidate(c: BankCredit) = PaymentCandidate(c.id, c.date, c.amount, c.counterparty, c.description.take(300))

    fun views(invoices: List<Invoice>, matches: Map<String, MatchResult> = emptyMap(),
        credits: List<BankCredit> = emptyList(), company: Company = Company()): List<InvoiceView> {
        val today = today()
        val byId = credits.associateBy { it.id }
        val credited = invoices.filter { it.definitive && it.creditFor != null }.groupBy { it.creditFor!! }
            .mapValues { (_, rows) -> rows.sumOf { it.totalIncl } }
        return invoices.map { i ->
            val match = matches[i.id]
            val (status, reason) = when {
                !i.definitive -> InvoiceStatus.CONCEPT to "Concept"
                i.totalIncl.signum() <= 0 -> InvoiceStatus.CREDIT to "Creditfactuur"
                i.paidOn != null -> InvoiceStatus.PAID to i.paidNote.ifBlank { "Betaald" }
                (credited[i.id] ?: BigDecimal.ZERO) + i.totalIncl <= BigDecimal.ZERO -> InvoiceStatus.CREDITED to "Volledig gecrediteerd"
                match?.likely != null -> InvoiceStatus.LIKELY to match.reason
                i.dueDate < today -> InvoiceStatus.OVERDUE to (match?.reason ?: "Vervaldatum verstreken")
                else -> InvoiceStatus.OPEN to (match?.reason ?: "Nog niet betaald")
            }
            val unsettled = status in setOf(InvoiceStatus.OPEN, InvoiceStatus.OVERDUE, InvoiceStatus.LIKELY)
            InvoiceView(i, status, reason, unsettled && !i.date.isAfter(today.minusMonths(2)),
                match?.candidates.orEmpty().map(::candidate), i.transactionIds.mapNotNull { byId[it] }.map(::candidate), paymentText(i, company))
        }
    }

    /** De ingestelde rekening met alle bekende bijschrijvingen en de facturen die ermee betaald zijn. */
    fun bankOverview(owner: String): BankOverview {
        val iban = companies.find(owner).paymentIban
        if (!secrets.bankConfigured) return BankOverview(false, iban, "", null, emptyList(), "De bankkoppeling met Robberts assistent is niet ingesteld.")
        if (iban.isBlank()) return BankOverview(true, "", "", null, emptyList(), "Kies bij Instellingen de rekening waarop je facturen betaald worden.")
        // list() legt eerst nieuwe betalingen vast, zodat de koppelingen hieronder actueel zijn.
        val invoices = list(owner).invoices.map { it.invoice }
        return try {
            val name = bank.accounts().firstOrNull { it.iban.replace(" ", "").uppercase() == iban }?.name.orEmpty()
            val credits = bank.credits(iban, "2000-01-01").sortedWith(compareByDescending<BankCredit> { it.date }.thenBy { it.id })
            BankOverview(true, iban, name, credits.minOfOrNull { it.date }, credits.map { c ->
                BankCreditView(c.id, c.date, c.amount, c.counterparty, c.description.take(500),
                    invoices.filter { c.id in it.transactionIds }.map { LinkedInvoice(it.id, it.number, it.customerName, it.totalIncl) })
            }, if (credits.isEmpty()) "Er zijn geen bijschrijvingen bekend op deze rekening. Controleer of de rekening in Robberts assistent gekoppeld is." else null)
        } catch (ex: Exception) {
            logger.warn("Bijschrijvingen ophalen mislukt: {}", ex.message)
            BankOverview(true, iban, "", null, emptyList(), "Bijschrijvingen ophalen bij Robberts assistent is mislukt.")
        }
    }

    fun view(owner: String, id: String): InvoiceView =
        list(owner).invoices.firstOrNull { it.invoice.id == id } ?: throw notFound()

    // --- Aanmaken en bewerken --------------------------------------------------------------

    /** Rompslomp-nummering: jaar + maand + doorlopend volgnummer binnen het jaar (2026040004). */
    fun nextNumber(owner: String, date: LocalDate): String {
        val highest = repository.numbersInYear(owner, date.year).filter { it.length == 10 && it.all(Char::isDigit) }
            .maxOfOrNull { it.takeLast(4).toInt() } ?: 0
        return "%d%02d%04d".format(date.year, date.monthValue, highest + 1)
    }

    fun create(owner: String, input: InvoiceInput): Invoice = store(owner, UUID.randomUUID().toString(), null, input)

    fun update(owner: String, id: String, input: InvoiceInput): Invoice = store(owner, id, get(owner, id), input)

    private fun store(owner: String, id: String, existing: Invoice?, input: InvoiceInput): Invoice {
        val date = if (input.date.isBlank()) today() else LocalDate.parse(input.date)
        val dueDate = if (input.dueDate.isBlank()) date.plusDays(companies.find(owner).paymentTermDays.toLong())
            else LocalDate.parse(input.dueDate)
        require(!dueDate.isBefore(date)) { "De vervaldatum ligt voor de factuurdatum" }
        val lines = input.lines.filter { it.description.isNotBlank() || it.unitPrice.signum() != 0 }
        if (input.definitive) {
            require(lines.isNotEmpty()) { "Een definitieve factuur heeft minstens één regel nodig" }
            require(input.customerName.isNotBlank()) { "Kies een klant voor deze factuur" }
        }
        val number = when {
            !input.definitive -> null
            !input.number.isNullOrBlank() -> input.number.trim()
            existing?.number != null -> existing.number
            else -> nextNumber(owner, date)
        }
        if (number != null) repository.findByNumber(owner, number)?.let {
            require(it.id == id) { "Factuurnummer $number bestaat al" }
        }
        val totals = InvoiceTotals.of(lines)
        val invoice = Invoice(
            id = id, owner = owner, number = number, definitive = input.definitive, date = date, dueDate = dueDate,
            contactId = input.contactId?.takeIf { contacts.find(owner, it) != null },
            customerName = input.customerName.trim(), customerContact = input.customerContact.trim(),
            customerAddress = input.customerAddress.trim(), customerPostcode = input.customerPostcode.trim(),
            customerCity = input.customerCity.trim(), customerCountry = input.customerCountry.trim(),
            customerEmail = input.customerEmail.trim(),
            description = input.description.trim().ifBlank { lines.firstOrNull()?.description.orEmpty() },
            lines = lines, introduction = input.introduction.trim(), notes = input.notes.trim(), totalExcl = totals.excl, totalVat = totals.vat, totalIncl = totals.incl,
            creditFor = input.creditFor?.takeIf { repository.find(owner, it) != null } ?: existing?.creditFor,
            paidOn = existing?.paidOn, paidSource = existing?.paidSource,
            paidTransactionId = existing?.paidTransactionId.orEmpty(), paidNote = existing?.paidNote.orEmpty(),
            rejectedTransactions = existing?.rejectedTransactions.orEmpty(),
            source = existing?.source ?: "APP", externalId = existing?.externalId.orEmpty(), hasOriginalPdf = false,
        )
        repository.save(invoice)
        // Na bewerken klopt de uit Rompslomp meegenomen PDF niet meer; vanaf nu maakt de app hem zelf.
        if (existing?.hasOriginalPdf == true) jdbc.update("update invoice set original_pdf = null where owner = ? and id = ?", owner, id)
        return get(owner, id)
    }

    fun delete(owner: String, id: String) {
        get(owner, id)
        repository.delete(owner, id)
    }

    private fun Invoice.asInput(lines: List<InvoiceLine> = this.lines) = InvoiceInput(
        contactId = contactId, customerName = customerName, customerContact = customerContact,
        customerAddress = customerAddress, customerPostcode = customerPostcode, customerCity = customerCity,
        customerCountry = customerCountry, customerEmail = customerEmail, description = description, lines = lines,
        introduction = introduction, notes = notes)

    /** Maakt van een concept een definitieve factuur; het nummer wordt nu toegekend. */
    fun finalize(owner: String, id: String): Invoice {
        val concept = get(owner, id)
        return store(owner, id, concept, concept.asInput().copy(definitive = true, number = concept.number,
            date = concept.date.toString(), dueDate = concept.dueDate.toString(), creditFor = concept.creditFor))
    }

    /** Kopie als nieuw concept met de datum van vandaag. */
    fun copy(owner: String, id: String): Invoice = create(owner, get(owner, id).asInput())

    /** Creditfactuur als concept: dezelfde regels met een negatief aantal. */
    fun credit(owner: String, id: String): Invoice {
        val original = get(owner, id)
        require(original.definitive && original.totalIncl.signum() > 0) { "Alleen een definitieve factuur kan gecrediteerd worden" }
        return create(owner, original.asInput(original.lines.map { it.copy(quantity = it.quantity.negate()) }).copy(
            creditFor = original.id, description = "Creditfactuur voor ${original.number}",
            notes = "Deze creditfactuur hoort bij factuur ${original.number}."))
    }

    // --- Betalingen ------------------------------------------------------------------------

    /** [action]: PAID (zelf als betaald markeren), UNPAID (terugdraaien) of REJECT (voorstel afwijzen). */
    fun decide(owner: String, id: String, action: String, date: String?, transactionId: String, note: String?): Invoice {
        val invoice = get(owner, id)
        require(invoice.definitive) { "Een concept kan niet betaald zijn" }
        val updated = when (action) {
            "PAID" -> invoice.copy(
                paidOn = date?.takeIf { it.isNotBlank() }?.let(LocalDate::parse) ?: today(), paidSource = "MANUAL",
                paidTransactionId = transactionId, paidNote = note?.takeIf { it.isNotBlank() } ?: "Door jou als betaald gemarkeerd",
                rejectedTransactions = invoice.rejectedTransactions - transactionId)
            "UNPAID" -> invoice.copy(paidOn = null, paidSource = null, paidTransactionId = "", paidNote = "",
                // Een automatische match die je terugdraait mag niet meteen opnieuw worden toegepast.
                rejectedTransactions = (invoice.rejectedTransactions + invoice.paidTransactionId.split(","))
                    .filter { it.isNotBlank() }.distinct().takeLast(50))
            "REJECT" -> {
                require(transactionId.isNotBlank()) { "Geen bijschrijving opgegeven" }
                invoice.copy(rejectedTransactions = (invoice.rejectedTransactions + transactionId).distinct().takeLast(50))
            }
            else -> throw IllegalArgumentException("Onbekende actie")
        }
        repository.save(updated)
        return updated
    }

    // --- PDF en zip ------------------------------------------------------------------------

    /** [generated] = true slaat de uit Rompslomp meegenomen PDF over en maakt hem altijd zelf. */
    fun pdf(owner: String, id: String, generated: Boolean = false): Pair<String, ByteArray> {
        val invoice = get(owner, id)
        val bytes = (if (invoice.hasOriginalPdf && !generated) repository.originalPdf(owner, id) else null)
            ?: InvoicePdf.render(invoice, companies.find(owner), companies.background(owner)?.second,
                invoice.creditFor?.let { repository.find(owner, it)?.number })
        return fileName(invoice) to bytes
    }

    private fun fileName(invoice: Invoice): String {
        val customer = invoice.customerName.replace(Regex("[^A-Za-z0-9 &._-]+"), "").trim().take(60)
        return listOf("Factuur", invoice.number ?: "concept", customer).filter { it.isNotBlank() }.joinToString(" ") + ".pdf"
    }

    fun zip(owner: String, ids: List<String>): ByteArray {
        require(ids.isNotEmpty()) { "Geen facturen geselecteerd" }
        require(ids.size <= 2_000) { "Te veel facturen" }
        val out = ByteArrayOutputStream()
        ZipOutputStream(out).use { zip ->
            val names = mutableSetOf<String>()
            ids.distinct().forEach { id ->
                val (name, bytes) = pdf(owner, id)
                var unique = name
                var counter = 2
                while (!names.add(unique)) unique = name.removeSuffix(".pdf") + " (${counter++}).pdf"
                zip.putNextEntry(ZipEntry(unique))
                zip.write(bytes)
                zip.closeEntry()
            }
        }
        return out.toByteArray()
    }

    // --- Jaaroverzicht ---------------------------------------------------------------------

    fun overview(owner: String, requestedYear: Int?): YearOverview {
        val all = list(owner).invoices.filter { it.invoice.definitive }
        val years = (all.map { it.invoice.date.year } + today().year).distinct().sortedDescending()
        val year = requestedYear ?: years.first()
        val rows = all.filter { it.invoice.date.year == year }.sortedBy { it.invoice.date }
        fun totals(list: List<InvoiceView>) = Totals(list.size, list.sumOf { it.invoice.totalExcl },
            list.sumOf { it.invoice.totalVat }, list.sumOf { it.invoice.totalIncl })
        val monthNames = listOf("januari", "februari", "maart", "april", "mei", "juni", "juli", "augustus", "september",
            "oktober", "november", "december")
        val unsettled = setOf(InvoiceStatus.OPEN, InvoiceStatus.OVERDUE, InvoiceStatus.LIKELY)
        return YearOverview(year, years, totals(rows), totals(rows.filter { it.status == InvoiceStatus.PAID }),
            totals(rows.filter { it.status in unsettled }),
            (1..4).map { q -> PeriodTotal("Kwartaal $q", totals(rows.filter { (it.invoice.date.monthValue + 2) / 3 == q })) },
            (1..12).map { m -> PeriodTotal(monthNames[m - 1], totals(rows.filter { it.invoice.date.monthValue == m })) },
            rows.groupBy { it.invoice.customerName }.map { CustomerTotal(it.key, totals(it.value)) }
                .sortedByDescending { it.totals.excl },
            rows)
    }

    /** Het jaaroverzicht als CSV (puntkomma-gescheiden, zodat Excel het direct opent). */
    fun overviewCsv(owner: String, year: Int): String {
        fun money(v: BigDecimal) = v.toPlainString().replace('.', ',')
        fun text(v: String) = "\"" + v.replace("\"", "\"\"") + "\""
        val labels = mapOf(InvoiceStatus.PAID to "Betaald", InvoiceStatus.OPEN to "Open", InvoiceStatus.OVERDUE to "Verlopen",
            InvoiceStatus.LIKELY to "Waarschijnlijk betaald", InvoiceStatus.CREDIT to "Creditfactuur",
            InvoiceStatus.CREDITED to "Gecrediteerd", InvoiceStatus.CONCEPT to "Concept")
        return buildString {
            append("Factuurnummer;Factuurdatum;Vervaldatum;Klant;Omschrijving;Excl. btw;Btw;Incl. btw;Status;Betaald op\r\n")
            overview(owner, year).invoices.forEach { v ->
                val i = v.invoice
                append(listOf(i.number.orEmpty(), formatDate(i.date), formatDate(i.dueDate), text(i.customerName),
                    text(i.description), money(i.totalExcl), money(i.totalVat), money(i.totalIncl), labels[v.status],
                    i.paidOn?.let(::formatDate).orEmpty()).joinToString(";")).append("\r\n")
            }
        }
    }
}
