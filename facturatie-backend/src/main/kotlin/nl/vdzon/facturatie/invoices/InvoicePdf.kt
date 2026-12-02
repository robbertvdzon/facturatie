package nl.vdzon.facturatie.invoices

import com.lowagie.text.Document
import com.lowagie.text.Element
import com.lowagie.text.Font
import com.lowagie.text.PageSize
import com.lowagie.text.Paragraph
import com.lowagie.text.Phrase
import com.lowagie.text.Rectangle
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

fun formatMoney(value: BigDecimal): String =
    "€ " + DecimalFormat("#,##0.00", DecimalFormatSymbols(Locale.of("nl", "NL"))).format(value)

fun formatDate(date: LocalDate): String = date.format(DateTimeFormatter.ofPattern("dd/MM/yyyy"))

private fun formatNumber(value: BigDecimal): String =
    DecimalFormat("#,##0.##", DecimalFormatSymbols(Locale.of("nl", "NL"))).format(value)

/** Maakt de factuur-PDF in dezelfde indeling als de facturen uit Rompslomp. */
object InvoicePdf {
    private val normal = Font(Font.HELVETICA, 10f)
    private val small = Font(Font.HELVETICA, 8.5f)
    private val bold = Font(Font.HELVETICA, 10f, Font.BOLD)
    private val title = Font(Font.HELVETICA, 12f, Font.BOLD)
    private val muted = Font(Font.HELVETICA, 8.5f, Font.NORMAL, Color(110, 110, 110))
    private val line = Color(200, 200, 200)

    private fun cell(text: String, font: Font = normal, align: Int = Element.ALIGN_LEFT, border: Int = Rectangle.NO_BORDER) =
        PdfPCell(Phrase(text, font)).apply {
            horizontalAlignment = align
            this.border = border
            borderColor = line
            paddingTop = 5f
            paddingBottom = 6f
        }

    private fun lines(vararg rows: Pair<String, Font>, align: Int = Element.ALIGN_LEFT) = PdfPCell().apply {
        border = Rectangle.NO_BORDER
        rows.filter { it.first.isNotBlank() }.forEach { (text, font) ->
            addElement(Paragraph(text, font).apply { alignment = align; leading = font.size + 4f })
        }
    }

    fun render(invoice: Invoice, company: Company): ByteArray {
        val out = ByteArrayOutputStream()
        val document = Document(PageSize.A4, 62f, 62f, 56f, 56f)
        PdfWriter.getInstance(document, out)
        document.addTitle("Factuur ${invoice.number ?: "concept"}")
        document.open()

        // Afzender rechtsboven.
        val sender = PdfPTable(1).apply { widthPercentage = 100f }
        sender.addCell(lines(
            company.name to bold, company.address to normal,
            listOf(company.postcode, company.city).filter { it.isNotBlank() }.joinToString(" ") to normal,
            " " to small,
            (if (company.vatNumber.isBlank()) "" else "Btw-nummer: ${company.vatNumber}") to small,
            (if (company.kvkNumber.isBlank()) "" else "KVK-nummer: ${company.kvkNumber}") to small,
            (if (company.phone.isBlank()) "" else "Tel.: ${company.phone}") to small,
            (if (company.iban.isBlank()) "" else "IBAN: ${company.iban}") to small,
            (if (company.bic.isBlank()) "" else "BIC: ${company.bic}") to small,
            align = Element.ALIGN_RIGHT))
        document.add(sender)

        // Geadresseerde links.
        val customer = PdfPTable(1).apply { widthPercentage = 100f; setSpacingBefore(8f) }
        customer.addCell(lines(
            invoice.customerName to bold,
            (if (invoice.customerContact.isBlank()) "" else "T.a.v. ${invoice.customerContact}") to normal,
            invoice.customerAddress to normal,
            listOf(invoice.customerPostcode, invoice.customerCity).filter { it.isNotBlank() }.joinToString(" ") to normal,
            invoice.customerCountry to normal))
        document.add(customer)

        // Kop met nummer en datums.
        val kind = if (invoice.totalIncl.signum() < 0) "Creditfactuur" else "Factuur"
        val header = PdfPTable(floatArrayOf(3f, 2f)).apply { widthPercentage = 100f; setSpacingBefore(70f) }
        header.addCell(PdfPCell(Phrase("$kind: ${invoice.number ?: "CONCEPT"}", title)).apply {
            border = Rectangle.NO_BORDER; verticalAlignment = Element.ALIGN_BOTTOM
        })
        header.addCell(lines("Factuurdatum: ${formatDate(invoice.date)}" to normal,
            "Vervaldatum: ${formatDate(invoice.dueDate)}" to normal, align = Element.ALIGN_RIGHT))
        document.add(header)

        // Factuurregels.
        val table = PdfPTable(floatArrayOf(1.1f, 6f, 2.2f)).apply { widthPercentage = 100f; setSpacingBefore(22f) }
        table.addCell(cell("Aantal", bold, border = Rectangle.BOTTOM))
        table.addCell(cell("Beschrijving", bold, border = Rectangle.BOTTOM))
        table.addCell(cell("Bedrag\nexcl. btw", bold, Element.ALIGN_RIGHT, Rectangle.BOTTOM))
        invoice.lines.forEach { row ->
            table.addCell(cell(formatNumber(row.quantity), border = Rectangle.BOTTOM))
            table.addCell(PdfPCell().apply {
                border = Rectangle.BOTTOM; borderColor = line; paddingBottom = 6f
                addElement(Paragraph(row.description, normal))
                addElement(Paragraph("Stuksprijs: ${formatMoney(row.unitPrice)}", muted))
            })
            table.addCell(cell(formatMoney(row.amount), align = Element.ALIGN_RIGHT, border = Rectangle.BOTTOM))
        }
        fun total(label: String, amount: BigDecimal, font: Font = normal) {
            table.addCell(PdfPCell(Phrase(label, font)).apply {
                colspan = 2; horizontalAlignment = Element.ALIGN_RIGHT; border = Rectangle.NO_BORDER; paddingTop = 5f
            })
            table.addCell(cell(formatMoney(amount), font, Element.ALIGN_RIGHT))
        }
        total("Totaalbedrag excl. btw", invoice.totalExcl)
        // Bij geïmporteerde facturen is het opgeslagen btw-bedrag leidend.
        val vatLines = InvoiceTotals.of(invoice.lines).vatLines
        if (vatLines.size == 1) total(vatLabel(vatLines[0].rate), invoice.totalVat)
        else vatLines.forEach { total(vatLabel(it.rate), it.vat) }
        total("Totaalbedrag incl. btw", invoice.totalIncl, bold)
        document.add(table)

        if (invoice.totalIncl.signum() > 0) {
            val account = if (company.iban.isBlank()) "" else " op rekeningnummer ${company.iban}" +
                (if (company.name.isBlank()) "" else " t.n.v. ${company.name}")
            val reference = invoice.number?.let { " onder vermelding van factuurnummer $it" }.orEmpty()
            document.add(Paragraph(
                "Gelieve dit bedrag van ${formatMoney(invoice.totalIncl)} over te maken voor: " +
                    "${formatDate(invoice.dueDate)}$account$reference.", normal).apply { spacingBefore = 28f })
        }
        if (invoice.notes.isNotBlank()) document.add(Paragraph(invoice.notes, normal).apply { spacingBefore = 14f })
        document.close()
        return out.toByteArray()
    }

    private fun vatLabel(rate: BigDecimal): String = when {
        rate.signum() == 0 -> "Btw (0%)"
        rate >= BigDecimal(15) -> "Btw hoog (${rate.setScale(1, RoundingMode.HALF_UP)}%)"
        else -> "Btw laag (${rate.setScale(1, RoundingMode.HALF_UP)}%)"
    }
}
