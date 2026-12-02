package nl.vdzon.facturatie.imports

import nl.vdzon.facturatie.auth.AuthService
import nl.vdzon.facturatie.company.Company
import nl.vdzon.facturatie.company.CompanyRepository
import nl.vdzon.facturatie.contacts.Contact
import nl.vdzon.facturatie.contacts.ContactRepository
import nl.vdzon.facturatie.invoices.Invoice
import nl.vdzon.facturatie.invoices.InvoiceLine
import nl.vdzon.facturatie.invoices.InvoiceRepository
import nl.vdzon.facturatie.invoices.InvoiceTotals
import org.springframework.transaction.annotation.Transactional
import org.springframework.web.bind.annotation.PostMapping
import org.springframework.web.bind.annotation.RequestBody
import org.springframework.web.bind.annotation.RequestHeader
import org.springframework.web.bind.annotation.RestController
import java.math.BigDecimal
import java.time.LocalDate
import java.util.Base64
import java.util.UUID

/** Het bestand dat `tools/rompslomp-export.js` in de browser maakt. */
data class RompslompExport(
    val company: Company? = null,
    val contacts: List<Contact> = emptyList(),
    val invoices: List<RompslompInvoice> = emptyList(),
)

data class RompslompInvoice(
    val externalId: String = "",
    val number: String? = null,
    val concept: Boolean = false,
    val date: String = "",
    val dueDate: String = "",
    val contactExternalId: String = "",
    val customerName: String = "",
    val customerContact: String = "",
    val customerAddress: String = "",
    val customerPostcode: String = "",
    val customerCity: String = "",
    val customerCountry: String = "",
    val description: String = "",
    val lines: List<InvoiceLine> = emptyList(),
    val totalExcl: BigDecimal? = null,
    val totalVat: BigDecimal? = null,
    val totalIncl: BigDecimal? = null,
    /** Betaaldatum volgens Rompslomp (jjjj-mm-dd), of leeg. */
    val paidOn: String? = null,
    val pdfBase64: String? = null,
)

data class ImportResult(val contactsAdded: Int, val contactsUpdated: Int, val invoicesAdded: Int, val invoicesUpdated: Int,
    val companyImported: Boolean)

@RestController
class RompslompImportController(
    private val auth: AuthService,
    private val companies: CompanyRepository,
    private val contacts: ContactRepository,
    private val invoices: InvoiceRepository,
    private val backgrounds: nl.vdzon.facturatie.company.BackgroundService,
) {
    /**
     * Eenmalige import; opnieuw draaien mag, en de app stuurt een groot bestand in delen (steeds een
     * paar facturen met hun PDF). Bestaande facturen (zelfde Rompslomp-id of nummer)
     * worden bijgewerkt, maar een betaling die hier al is vastgelegd blijft staan.
     */
    @PostMapping("/api/v1/import/rompslomp")
    @Transactional
    fun import(@RequestHeader("Authorization", required = false) header: String?, @RequestBody export: RompslompExport): ImportResult {
        val owner = auth.requireAuthorization(header)
        require(export.invoices.size <= 5_000 && export.contacts.size <= 5_000) { "Importbestand is te groot" }

        // Bedrijfsgegevens alleen overnemen als er hier nog niets is ingevuld.
        val importCompany = export.company != null && companies.find(owner).name.isBlank()
        if (importCompany) companies.save(owner, export.company!!)

        var contactsAdded = 0
        var contactsUpdated = 0
        val contactIds = mutableMapOf<String, String>()
        export.contacts.forEach { c ->
            val existing = contacts.findByExternalId(owner, c.externalId)
            if (existing == null) contactsAdded++ else contactsUpdated++
            contactIds[c.externalId] = contacts.save(owner, c.copy(id = existing?.id.orEmpty())).id
        }

        var added = 0
        var updated = 0
        val current = invoices.list(owner)
        export.invoices.forEach { r ->
            // Eerst op Rompslomp-id; op nummer alleen bij facturen die niet uit Rompslomp komen. In
            // Rompslomp kunnen twee facturen hetzelfde nummer hebben (factuur en creditfactuur).
            val existing = current.firstOrNull { r.externalId.isNotBlank() && it.externalId == r.externalId }
                ?: r.number?.let { n -> current.firstOrNull { it.number == n && it.externalId.isBlank() } }
            if (existing == null) added++ else updated++
            val totals = InvoiceTotals.of(r.lines)
            val date = LocalDate.parse(r.date)
            val definitive = !r.concept && !r.number.isNullOrBlank()
            invoices.save(Invoice(
                id = existing?.id ?: UUID.randomUUID().toString(), owner = owner,
                number = if (definitive) r.number else null, definitive = definitive, date = date,
                dueDate = r.dueDate.takeIf { it.isNotBlank() }?.let(LocalDate::parse) ?: date,
                // Bij een import in delen zijn de contacten al met het eerste deel aangemaakt.
                contactId = contactIds[r.contactExternalId] ?: contacts.findByExternalId(owner, r.contactExternalId)?.id
                    ?: existing?.contactId,
                customerName = r.customerName, customerContact = r.customerContact, customerAddress = r.customerAddress,
                customerPostcode = r.customerPostcode, customerCity = r.customerCity, customerCountry = r.customerCountry,
                customerEmail = existing?.customerEmail.orEmpty(),
                description = r.description.ifBlank { r.lines.firstOrNull()?.description.orEmpty() }, lines = r.lines,
                introduction = existing?.introduction.orEmpty(), notes = existing?.notes.orEmpty(),
                // De bedragen uit Rompslomp zijn leidend; alleen als ze ontbreken rekenen we zelf.
                totalExcl = r.totalExcl ?: totals.excl, totalVat = r.totalVat ?: totals.vat, totalIncl = r.totalIncl ?: totals.incl,
                creditFor = existing?.creditFor,
                paidOn = existing?.paidOn ?: r.paidOn?.takeIf { it.isNotBlank() }?.let(LocalDate::parse),
                paidSource = existing?.paidSource ?: r.paidOn?.takeIf { it.isNotBlank() }?.let { "IMPORT" },
                paidTransactionId = existing?.paidTransactionId.orEmpty(),
                paidNote = existing?.paidNote?.ifBlank { null } ?: r.paidOn?.takeIf { it.isNotBlank() }?.let { "Volgens Rompslomp betaald" }.orEmpty(),
                rejectedTransactions = existing?.rejectedTransactions.orEmpty(),
                source = "ROMPSLOMP", externalId = r.externalId, hasOriginalPdf = false,
            ), r.pdfBase64?.takeIf { it.isNotBlank() }?.let { Base64.getDecoder().decode(it) })
        }
        // Opmaak uit Rompslomp meenemen (briefpapier, stuksprijs, betaaltekst) als die hier nog niet is ingesteld.
        if (importCompany || companies.background(owner) == null && companies.find(owner).paymentText.isBlank()) {
            runCatching { backgrounds.adoptFromImport(owner) }
        }
        return ImportResult(contactsAdded, contactsUpdated, added, updated, importCompany)
    }
}
