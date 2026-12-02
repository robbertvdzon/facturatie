package nl.vdzon.facturatie.invoices

import java.math.BigDecimal
import java.math.RoundingMode
import java.time.LocalDate

data class InvoiceLine(
    val quantity: BigDecimal = BigDecimal.ONE,
    val description: String = "",
    val unitPrice: BigDecimal = BigDecimal.ZERO,
    /** Btw-percentage, bijvoorbeeld 21, 9 of 0. */
    val vatRate: BigDecimal = BigDecimal("21"),
) {
    val amount: BigDecimal get() = (quantity * unitPrice).setScale(2, RoundingMode.HALF_UP)
}

data class VatTotal(val rate: BigDecimal, val base: BigDecimal, val vat: BigDecimal)

data class InvoiceTotals(val excl: BigDecimal, val vat: BigDecimal, val incl: BigDecimal, val vatLines: List<VatTotal>) {
    companion object {
        /** Btw wordt per tarief over het totaal berekend, niet per regel (zo doet Rompslomp het ook). */
        fun of(lines: List<InvoiceLine>): InvoiceTotals {
            val vatLines = lines.groupBy { it.vatRate.stripTrailingZeros() }.map { (rate, rows) ->
                val base = rows.sumOf { it.amount }
                VatTotal(rate, base, (base * rate / BigDecimal(100)).setScale(2, RoundingMode.HALF_UP))
            }.sortedByDescending { it.rate }
            val excl = lines.sumOf { it.amount }.setScale(2, RoundingMode.HALF_UP)
            val vat = vatLines.sumOf { it.vat }.setScale(2, RoundingMode.HALF_UP)
            return InvoiceTotals(excl, vat, excl + vat, vatLines)
        }
    }
}

data class Invoice(
    val id: String,
    val owner: String,
    /** Leeg zolang de factuur een concept is. */
    val number: String?,
    val definitive: Boolean,
    val date: LocalDate,
    val dueDate: LocalDate,
    val contactId: String?,
    val customerName: String,
    val customerContact: String,
    val customerAddress: String,
    val customerPostcode: String,
    val customerCity: String,
    val customerCountry: String,
    val customerEmail: String,
    val description: String,
    val lines: List<InvoiceLine>,
    /** Tekst boven de factuurregels. */
    val introduction: String = "",
    val notes: String,
    val totalExcl: BigDecimal,
    val totalVat: BigDecimal,
    val totalIncl: BigDecimal,
    /** Id van de factuur die door deze creditfactuur (deels) wordt teruggedraaid. */
    val creditFor: String?,
    val paidOn: LocalDate?,
    /** BANK (factuurnummer in bijschrijving), MANUAL (zelf gemarkeerd) of IMPORT (uit Rompslomp). */
    val paidSource: String?,
    val paidTransactionId: String,
    val paidNote: String,
    val rejectedTransactions: List<String>,
    /** APP of ROMPSLOMP. */
    val source: String,
    val externalId: String,
    val hasOriginalPdf: Boolean,
) {
    /** Een factuur kan in delen betaald zijn; de id's staan kommagescheiden opgeslagen. */
    @get:com.fasterxml.jackson.annotation.JsonIgnore
    val transactionIds: List<String> get() = paidTransactionId.split(",").filter { it.isNotBlank() }
}

/** Wat de frontend instuurt bij aanmaken of bewerken. */
data class InvoiceInput(
    val number: String? = null,
    val definitive: Boolean = false,
    val date: String = "",
    val dueDate: String = "",
    val contactId: String? = null,
    val customerName: String = "",
    val customerContact: String = "",
    val customerAddress: String = "",
    val customerPostcode: String = "",
    val customerCity: String = "",
    val customerCountry: String = "",
    val customerEmail: String = "",
    val description: String = "",
    val lines: List<InvoiceLine> = emptyList(),
    val introduction: String = "",
    val notes: String = "",
    val creditFor: String? = null,
)

enum class InvoiceStatus { CONCEPT, OPEN, OVERDUE, LIKELY, PAID, CREDITED, CREDIT }

data class PaymentCandidate(val transactionId: String, val date: String, val amount: BigDecimal,
    val counterparty: String, val description: String)

/** Een factuur met de afgeleide betaalstatus, zoals de lijst en het detailscherm die tonen. */
data class InvoiceView(
    val invoice: Invoice,
    val status: InvoiceStatus,
    val statusReason: String,
    /** Open en al twee maanden of langer oud: hiervoor komt een melding bij het openen van de app. */
    val late: Boolean,
    val candidates: List<PaymentCandidate>,
    /** De bijschrijving(en) waarmee de factuur betaald is, voor zover nog bekend bij de bank. */
    val payments: List<PaymentCandidate> = emptyList(),
    /** De betaaltekst zoals die onder de factuur komt. */
    val paymentText: String = "",
)

data class LinkedInvoice(val id: String, val number: String?, val customerName: String, val totalIncl: BigDecimal)
/** Een bijschrijving op de ingestelde rekening, met de factuur of facturen die ermee betaald zijn. */
data class BankCreditView(val transactionId: String, val date: String, val amount: BigDecimal, val counterparty: String,
    val description: String, val invoices: List<LinkedInvoice>)
data class BankOverview(val configured: Boolean, val iban: String, val accountName: String, val from: String?,
    val credits: List<BankCreditView>, val warning: String?)

data class InvoiceListResponse(
    val invoices: List<InvoiceView>,
    val years: List<Int>,
    val late: List<InvoiceView>,
    val bankWarning: String?,
    val bankFrom: String?,
)

data class Totals(val count: Int, val excl: BigDecimal, val vat: BigDecimal, val incl: BigDecimal)
data class PeriodTotal(val label: String, val totals: Totals)
data class CustomerTotal(val customer: String, val totals: Totals)
data class YearOverview(
    val year: Int,
    val years: List<Int>,
    val total: Totals,
    val paid: Totals,
    val open: Totals,
    val quarters: List<PeriodTotal>,
    val months: List<PeriodTotal>,
    val customers: List<CustomerTotal>,
    val invoices: List<InvoiceView>,
)
