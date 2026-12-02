package nl.vdzon.facturatie

import nl.vdzon.facturatie.bank.BankCredit
import nl.vdzon.facturatie.company.Company
import nl.vdzon.facturatie.company.CompanyRepository
import nl.vdzon.facturatie.invoices.InvoiceInput
import nl.vdzon.facturatie.invoices.InvoiceLine
import nl.vdzon.facturatie.invoices.InvoiceMatcher
import nl.vdzon.facturatie.invoices.InvoiceService
import nl.vdzon.facturatie.invoices.InvoiceStatus
import org.junit.jupiter.api.Test
import org.springframework.beans.factory.annotation.Autowired
import org.springframework.boot.test.context.SpringBootTest
import java.math.BigDecimal
import kotlin.test.assertEquals
import kotlin.test.assertTrue

@SpringBootTest(properties = [
    "FACT_PREVIEW_SKIP_GOOGLE_AUTH=true",
    "spring.datasource.url=jdbc:h2:mem:test;MODE=PostgreSQL;DATABASE_TO_LOWER=TRUE;DEFAULT_NULL_ORDERING=HIGH;DB_CLOSE_DELAY=-1",
])
class FacturatieApplicationTest {
    @Autowired lateinit var invoices: InvoiceService
    @Autowired lateinit var companies: CompanyRepository
    @Autowired lateinit var importer: nl.vdzon.facturatie.imports.RompslompImportController
    private val owner = "test@example.com"

    private fun input(definitive: Boolean) = InvoiceInput(definitive = definitive, date = "2026-04-27", customerName = "Voorbeeld Contracting B.V.",
        lines = listOf(InvoiceLine(BigDecimal(136), "Kotlin backend ontwikkelaar", BigDecimal("89.00"), BigDecimal(21))))

    @Test
    fun `factuur krijgt totalen, nummer en pdf`() {
        companies.save(owner, Company(name = "Test B.V.", iban = "NL00TEST0123456789", paymentTermDays = 30))
        val concept = invoices.create(owner, input(false))
        assertEquals(null, concept.number)
        val invoice = invoices.update(owner, concept.id, input(true))
        assertEquals("2026040001", invoice.number)
        assertEquals(BigDecimal("12104.00"), invoice.totalExcl)
        assertEquals(BigDecimal("2541.84"), invoice.totalVat)
        assertEquals(BigDecimal("14645.84"), invoice.totalIncl)
        assertEquals("2026-05-27", invoice.dueDate.toString())
        assertEquals("2026050002", invoices.nextNumber(owner, java.time.LocalDate.parse("2026-05-01")))
        val (name, pdf) = invoices.pdf(owner, invoice.id)
        assertTrue(name.startsWith("Factuur 2026040001"))
        assertEquals("%PDF", String(pdf.copyOfRange(0, 4)))
        assertTrue(invoices.zip(owner, listOf(invoice.id)).size > 500)

        val credit = invoices.update(owner, invoices.credit(owner, invoice.id).id,
            invoices.credit(owner, invoice.id).let { c -> InvoiceInput(definitive = true, date = "2026-05-01",
                customerName = c.customerName, lines = c.lines, creditFor = invoice.id) })
        assertEquals(BigDecimal("-14645.84"), credit.totalIncl)
        val views = invoices.list(owner).invoices
        assertEquals(InvoiceStatus.CREDITED, views.first { it.invoice.id == invoice.id }.status)
        assertEquals(1, invoices.overview(owner, 2026).quarters[1].totals.count - 1)
    }

    @Test
    fun `factuurnummer in bijschrijving telt als betaald`() {
        val invoice = invoices.create("match@example.com", input(true))
        fun credit(id: String, amount: String, text: String) = BankCredit(id, "NL00", "2026-05-10", BigDecimal(amount), "Voorbeeld Contracting", text)
        val paid = InvoiceMatcher.match(listOf(invoice), listOf(credit("a", "14645.84", "Factuur ${invoice.number}")), emptySet())
        assertEquals(listOf("a"), paid.getValue(invoice.id).paidBy.map { it.id })
        val likely = InvoiceMatcher.match(listOf(invoice), listOf(credit("b", "14645.84", "betaling")), emptySet())
        assertEquals("b", likely.getValue(invoice.id).likely?.id)
        val none = InvoiceMatcher.match(listOf(invoice), listOf(credit("c", "10.00", "iets anders")), emptySet())
        assertTrue(none.getValue(invoice.id).paidBy.isEmpty() && none.getValue(invoice.id).likely == null)
    }

    @Test
    fun `betaalde factuur toont de bijschrijving waarmee hij betaald is`() {
        val owner = "betaling@example.com"
        val invoice = invoices.create(owner, input(true))
        val credit = BankCredit("a".repeat(64), "NL00", "2026-05-10", BigDecimal("14645.84"), "Voorbeeld Contracting", "Factuur ${invoice.number}")
        val paid = invoices.decide(owner, invoice.id, "PAID", credit.date, credit.id, null)
        val view = invoices.views(listOf(paid), credits = listOf(credit)).single()
        assertEquals(InvoiceStatus.PAID, view.status)
        assertEquals(listOf(credit.id), view.payments.map { it.transactionId })
        assertEquals("2026-05-10", view.payments.single().date)
        // Zonder bankkoppeling is het overzicht leeg, met uitleg.
        assertTrue(invoices.bankOverview(owner).warning != null)
    }

    @Test
    fun `import in delen koppelt contacten en staat dubbele nummers uit Rompslomp toe`() {
        val header = "Bearer x" // login is in de test overgeslagen; de eigenaar is de preview-gebruiker
        fun invoice(id: String, amount: String) = nl.vdzon.facturatie.imports.RompslompInvoice(externalId = id, number = "2022020002",
            date = "2022-02-03", dueDate = "2022-03-05", contactExternalId = "c1", customerName = "Klant",
            lines = listOf(InvoiceLine(BigDecimal.ONE, "Werk", BigDecimal(amount), BigDecimal(21))))
        val contact = nl.vdzon.facturatie.contacts.Contact(companyName = "Klant", externalId = "c1")
        importer.import(header, nl.vdzon.facturatie.imports.RompslompExport(contacts = listOf(contact), invoices = listOf(invoice("a", "25"))))
        // Tweede deel: geen contacten meer, wel een creditfactuur met hetzelfde nummer.
        val second = importer.import(header, nl.vdzon.facturatie.imports.RompslompExport(invoices = listOf(invoice("b", "-400"))))
        assertEquals(1, second.invoicesAdded)
        val rows = invoices.list("preview@facturatie.local").invoices.filter { it.invoice.number == "2022020002" }
        assertEquals(2, rows.size)
        assertTrue(rows.all { it.invoice.contactId != null })
        // Nog een keer hetzelfde deel inlezen maakt niets dubbel aan.
        assertEquals(1, importer.import(header, nl.vdzon.facturatie.imports.RompslompExport(invoices = listOf(invoice("b", "-400")))).invoicesUpdated)
    }
}
