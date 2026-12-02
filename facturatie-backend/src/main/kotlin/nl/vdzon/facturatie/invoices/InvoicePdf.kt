package nl.vdzon.facturatie.invoices

import com.lowagie.text.Document
import com.lowagie.text.Element
import com.lowagie.text.Font
import com.lowagie.text.PageSize
import com.lowagie.text.Paragraph
import com.lowagie.text.Phrase
import com.lowagie.text.Rectangle
import com.lowagie.text.pdf.BaseFont
import com.lowagie.text.pdf.ColumnText
import com.lowagie.text.pdf.PdfPCell
import com.lowagie.text.pdf.PdfPTable
import com.lowagie.text.pdf.PdfWriter
import nl.vdzon.facturatie.company.Company
import java.awt.Color
import java.io.ByteArrayOutputStream
import java.math.BigDecimal
import java.math.RoundingMode
import java.text.DecimalFormat
import java.text.DecimalFormatSymbols
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale

/** € 1.234,56; negatief zoals Rompslomp het schrijft: -€ 400,00. */
fun formatMoney(value: BigDecimal): String = (if (value.signum() < 0) "-€ " else "€ ") +
    DecimalFormat("#,##0.00", DecimalFormatSymbols(Locale.of("nl", "NL"))).format(value.abs())

fun formatDate(date: LocalDate): String = date.format(DateTimeFormatter.ofPattern("dd/MM/yyyy"))

/** Aantallen zoals Rompslomp ze toont: zonder overbodige nullen en met een punt (136, 1.5, 0.25). */
fun formatQuantity(value: BigDecimal): String =
    if (value.signum() == 0) "0" else value.stripTrailingZeros().toPlainString()

/** De standaardzin van Rompslomp; de regelovergang voor het rekeningnummer hoort erbij. */
const val DEFAULT_PAYMENT_TEXT =
    "Gelieve dit bedrag van {bedrag} over te maken voor: {vervaldatum} op rekeningnummer:\n{iban} t.n.v. {bedrijf} o.v.v. \"Factuur {nummer}\"."

/**
 * De betaaltekst onder de factuur: de eigen tekst van de onderneming (of anders de standaardzin)
 * met de plaatshouders ingevuld. Leeg bij creditfacturen.
 */
fun paymentText(invoice: Invoice, company: Company): String {
    if (invoice.totalIncl.signum() <= 0) return ""
    return company.paymentText.ifBlank { DEFAULT_PAYMENT_TEXT }
        .replace("{bedrag}", formatMoney(invoice.totalIncl)).replace("{vervaldatum}", formatDate(invoice.dueDate))
        .replace("{iban}", company.iban).replace("{nummer}", invoice.number ?: "").replace("{bedrijf}", company.name)
}

/**
 * Maakt de factuur-PDF. Maten, posities en lettergroottes zijn overgenomen van de facturen uit
 * Rompslomp, zodat een nieuwe factuur er voor de klant hetzelfde uitziet als de oude.
 */
object InvoicePdf {
    // Rompslomp zet facturen in Kanit; zonder die fontbestanden valt de PDF terug op Helvetica.
    private val regularBase: BaseFont? = loadFont("fonts/Kanit-Regular.ttf")
    private val semiBoldBase: BaseFont? = loadFont("fonts/Kanit-SemiBold.ttf")

    private fun loadFont(resource: String): BaseFont? = runCatching {
        val bytes = InvoicePdf::class.java.classLoader.getResourceAsStream(resource)?.use { it.readBytes() } ?: return null
        BaseFont.createFont(resource.substringAfterLast('/'), BaseFont.IDENTITY_H, BaseFont.EMBEDDED, true, bytes, null)
    }.getOrNull()

    private fun regular(size: Float) = regularBase?.let { Font(it, size) } ?: Font(Font.HELVETICA, size)
    private fun strong(size: Float) = semiBoldBase?.let { Font(it, size) } ?: Font(Font.HELVETICA, size, Font.BOLD)

    private const val LEFT = 42f
    private const val RIGHT = 43f
    private val right = PageSize.A4.width - RIGHT
    private val top = PageSize.A4.height

    /** [creditedNumber]: bij een creditfactuur het nummer van de factuur die ermee wordt teruggedraaid. */
    fun render(invoice: Invoice, company: Company, background: ByteArray? = null, creditedNumber: String? = null): ByteArray {
        val out = ByteArrayOutputStream()
        // Briefpapier heeft meestal een voet met beeld; daar blijft de tekst boven.
        val document = Document(PageSize.A4, LEFT, RIGHT, 40f, if (background == null) 50f else 150f)
        val writer = PdfWriter.getInstance(document, out)
        if (background != null) {
            val image = com.lowagie.text.Image.getInstance(background).apply {
                scaleAbsolute(PageSize.A4.width, PageSize.A4.height)
                setAbsolutePosition(0f, 0f)
            }
            // Op elke pagina, onder de tekst.
            writer.pageEvent = object : com.lowagie.text.pdf.PdfPageEventHelper() {
                override fun onEndPage(writer: PdfWriter, document: Document) {
                    writer.directContentUnder.addImage(image)
                }
            }
        }
        document.addTitle("Factuur ${invoice.number ?: "concept"}")
        document.open()
        val canvas = writer.directContent

        /** Zet regels onder elkaar op een vaste plek; [y] is de afstand van de bovenrand tot de eerste regel. */
        fun block(lines: List<Pair<String, Font>>, x: Float, y: Float, leading: Float, align: Int) {
            lines.forEachIndexed { index, (text, font) ->
                ColumnText.showTextAligned(canvas, align, Phrase(text, font), x, top - y - index * leading, 0f)
            }
        }

        // Afzender rechtsboven: naam en adres, een witregel, dan de kleine regels.
        val sender = listOf(company.name to strong(10f), company.address to regular(10f),
            listOf(company.postcode, company.city).filter { it.isNotBlank() }.joinToString(" ") to regular(10f))
            .filter { it.first.isNotBlank() }
        block(sender, right, 53f, 15.2f, Element.ALIGN_RIGHT)
        val details = listOf("Btw-nummer" to company.vatNumber, "KVK-nummer" to company.kvkNumber, "Tel." to company.phone,
            "IBAN" to company.iban, "BIC" to company.bic).filter { it.second.isNotBlank() }
            .map { "${it.first}: ${it.second}" to regular(8f) }
        block(details, right, 53f + sender.size * 15.2f + 15f, 15f, Element.ALIGN_RIGHT)

        // Geadresseerde, ingesprongen zodat hij in een venster-envelop past.
        val customer = listOf(invoice.customerName to strong(12f),
            (if (invoice.customerContact.isBlank()) "" else "T.a.v. ${invoice.customerContact}") to regular(12f),
            invoice.customerAddress to regular(12f),
            listOf(invoice.customerPostcode, invoice.customerCity).filter { it.isNotBlank() }.joinToString(" ") to regular(12f),
            invoice.customerCountry to regular(12f)).filter { it.first.isNotBlank() }
        block(customer, 85f, 183f, 18f, Element.ALIGN_LEFT)

        // Nummer links, datums rechts.
        val kind = if (invoice.totalIncl.signum() < 0) "Creditfactuur" else "Factuur"
        block(listOf("$kind: ${invoice.number ?: "CONCEPT"}" to strong(11.5f)), LEFT, 316f, 0f, Element.ALIGN_LEFT)
        block(listOf("Factuurdatum: ${formatDate(invoice.date)}" to regular(10f),
            "Vervaldatum: ${formatDate(invoice.dueDate)}" to regular(10f)), right, 301f, 15.5f, Element.ALIGN_RIGHT)

        if (!creditedNumber.isNullOrBlank()) {
            block(listOf("Betreft: Creditfactuur voor factuur: $creditedNumber" to regular(9f)), LEFT, 336f, 0f, Element.ALIGN_LEFT)
        }

        // Alles hierna loopt mee met de inhoud en begint onder de kop.
        document.add(Paragraph(" ", regular(1f)).apply { spacingAfter = 302f - (if (invoice.introduction.isBlank()) 0f else 4f) })
        if (invoice.introduction.isNotBlank()) {
            document.add(Paragraph(invoice.introduction, regular(10f)).apply { setLeading(15f); spacingAfter = 10f })
        }

        fun cell(text: String, font: Font, align: Int = Element.ALIGN_LEFT) = PdfPCell(Phrase(text, font)).apply {
            horizontalAlignment = align
            border = Rectangle.NO_BORDER
            borderColor = Color.BLACK
            borderWidth = 0.9f
            paddingLeft = 0f
            paddingRight = 0f
            paddingTop = 3f
            paddingBottom = 4.3f
            setLeading(14.3f, 0f)
        }

        // Factuurregels: kleine kop met een lijn eronder, regels zonder tussenlijnen.
        val table = PdfPTable(floatArrayOf(40f, 401f, 69f)).apply { widthPercentage = 100f; headerRows = 1 }
        table.addCell(cell("Aantal", regular(8f)).apply { border = Rectangle.BOTTOM; verticalAlignment = Element.ALIGN_TOP })
        table.addCell(cell("Beschrijving", regular(8f)).apply { border = Rectangle.BOTTOM })
        table.addCell(cell("Bedrag\nexcl. btw", regular(8f), Element.ALIGN_RIGHT).apply { border = Rectangle.BOTTOM })
        invoice.lines.forEachIndexed { index, row ->
            val last = index == invoice.lines.lastIndex
            val description = if (company.showUnitPrice) "${row.description}\nStuksprijs: ${formatMoney(row.unitPrice)}" else row.description
            // De beschrijving loopt niet door tot tegen het bedrag.
            listOf(cell(formatQuantity(row.quantity), regular(10f)), cell(description, regular(10f)).apply { paddingRight = 70f },
                cell(formatMoney(row.amount), regular(10f), Element.ALIGN_RIGHT)).forEach {
                if (index == 0) it.paddingTop = 5f
                if (company.showUnitPrice) it.paddingBottom = 6.3f
                if (last) it.border = Rectangle.BOTTOM
                table.addCell(it)
            }
        }
        fun total(label: String, amount: BigDecimal, font: Font, lineAbove: Boolean = false) {
            listOf(cell(label, font, Element.ALIGN_RIGHT).apply { colspan = 2 }, cell(formatMoney(amount), font, Element.ALIGN_RIGHT)).forEach {
                // Met stuksprijzen zet Rompslomp de totaalregels ruimer.
                it.paddingTop = if (company.showUnitPrice) 6f else 3f
                it.paddingBottom = if (company.showUnitPrice) 7.7f else 4.6f
                if (lineAbove) it.border = Rectangle.TOP
                table.addCell(it)
            }
        }
        total("Totaalbedrag excl. btw", invoice.totalExcl, regular(10f))
        // Bij geïmporteerde facturen is het opgeslagen btw-bedrag leidend.
        val vatLines = InvoiceTotals.of(invoice.lines).vatLines
        if (vatLines.size == 1) total(vatLabel(vatLines[0].rate), invoice.totalVat, regular(10f))
        else vatLines.forEach { total(vatLabel(it.rate), it.vat, regular(10f)) }
        total("Totaalbedrag incl. btw", invoice.totalIncl, strong(10f), lineAbove = true)
        document.add(table)

        val payment = paymentText(invoice, company)
        if (payment.isNotBlank()) {
            document.add(Paragraph(payment, regular(10f)).apply { setLeading(19.3f); spacingBefore = 34f })
        }
        if (invoice.notes.isNotBlank()) {
            document.add(Paragraph(invoice.notes, regular(10f)).apply { setLeading(15f); spacingBefore = 14f })
        }
        document.close()
        return out.toByteArray()
    }

    private fun vatLabel(rate: BigDecimal): String = when {
        rate.signum() == 0 -> "Btw (0%)"
        rate >= BigDecimal(15) -> "Btw hoog (${rate.setScale(1, RoundingMode.HALF_UP)}%)"
        else -> "Btw laag (${rate.setScale(1, RoundingMode.HALF_UP)}%)"
    }
}
