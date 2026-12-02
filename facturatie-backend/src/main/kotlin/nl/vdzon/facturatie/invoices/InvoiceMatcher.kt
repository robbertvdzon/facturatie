package nl.vdzon.facturatie.invoices

import nl.vdzon.facturatie.bank.BankCredit
import java.text.Normalizer

/** Uitkomst van de betaalcontrole voor één open factuur. */
data class MatchResult(
    /** Zeker betaald: het factuurnummer staat in de bijschrijving(en) en het bedrag klopt. */
    val paidBy: List<BankCredit> = emptyList(),
    /** Waarschijnlijk betaald: zelfde bedrag en herkenbare klantnaam. Moet je zelf bevestigen. */
    val likely: BankCredit? = null,
    val candidates: List<BankCredit> = emptyList(),
    val reason: String = "",
)

private val stopWords = setOf("van", "der", "den", "voor", "het", "een", "the", "and", "stichting", "vereniging",
    "afdeling", "holding", "beheer", "com", "www")

private fun fold(value: String): String = Normalizer.normalize(value, Normalizer.Form.NFD)
    .replace(Regex("\\p{M}+"), "").lowercase()
private fun tokens(value: String): List<String> = fold(value).split(Regex("[^a-z0-9]+"))
    .filter { it.length >= 3 && it !in stopWords }.distinct()
private fun compact(value: String): String = fold(value).replace(Regex("[^a-z0-9]+"), "")

internal fun customerNameMatches(invoice: Invoice, credit: BankCredit): Boolean {
    val text = credit.counterparty + " " + credit.description
    val words = tokens(text).toSet()
    val company = tokens(invoice.customerName)
    if (company.isNotEmpty()) {
        val whole = compact(invoice.customerName)
        if (whole.length >= 5 && compact(text).contains(whole)) return true
        if (company.count { it in words } >= (company.size + 1) / 2) return true
    }
    val person = tokens(invoice.customerContact)
    return person.size >= 2 && person.all { it in words }
}

/** Het nummer moet los staan; gespatieerde nummers ("2026 0400 04") tellen ook. */
internal fun invoiceNumberMentioned(number: String, text: String): Boolean {
    if (number.length < 4) return false
    if (Regex("(?<![A-Za-z0-9])${Regex.escape(number)}(?![A-Za-z0-9])").containsMatchIn(text)) return true
    return number.length >= 8 && Regex("(?<![0-9])${number.toList().joinToString("[ .-]?") { Regex.escape(it.toString()) }}(?![0-9])")
        .containsMatchIn(text)
}

/**
 * Zoekt bij open facturen de bijbehorende bijschrijvingen. Dezelfde regels als de factuurcontrole
 * in robberts-assistent: alleen een factuurnummer met kloppend bedrag telt als zeker betaald.
 */
object InvoiceMatcher {
    fun match(open: List<Invoice>, allCredits: List<BankCredit>, usedTransactionIds: Set<String>): Map<String, MatchResult> {
        val credits = allCredits.filter { it.id !in usedTransactionIds }.sortedWith(compareBy<BankCredit> { it.date }.thenBy { it.id })
        val used = mutableSetOf<String>()
        val result = mutableMapOf<String, MatchResult>()
        val invoices = open.filter { it.number != null && it.totalIncl.signum() > 0 }

        // 1. Factuurnummer in de omschrijving, ook als één bijschrijving meerdere facturen dekt.
        val mentions = credits.associateWith { c ->
            val text = c.counterparty + " " + c.description
            invoices.filter { c.id !in it.rejectedTransactions && invoiceNumberMentioned(it.number!!, text) }
        }.filterValues { it.isNotEmpty() }
        mentions.forEach { (credit, mentioned) ->
            val pending = mentioned.filter { it.id !in result }
            if (credit.id !in used && pending.isNotEmpty() && pending.sumOf { it.totalIncl }.compareTo(credit.amount) == 0) {
                used += credit.id
                pending.forEach { result[it.id] = MatchResult(paidBy = listOf(credit), reason =
                    if (pending.size == 1) "Factuurnummer staat in de bijschrijving"
                    else "Samen met ${pending.size - 1} andere factuur/facturen in één bijschrijving betaald") }
            }
        }
        invoices.filter { it.id !in result }.forEach { i ->
            val own = mentions.filter { (c, mentioned) -> c.id !in used && mentioned.any { it.id == i.id } }.keys.toList()
            if (own.isEmpty()) return@forEach
            val total = own.sumOf { it.amount }
            if (own.all { mentions.getValue(it).size == 1 } && total.compareTo(i.totalIncl) == 0) {
                used += own.map { it.id }
                result[i.id] = MatchResult(paidBy = own, reason = "In ${own.size} delen betaald; factuurnummer staat in de bijschrijving")
            } else result[i.id] = MatchResult(candidates = own, reason =
                "Factuurnummer gevonden, maar ${formatMoney(total)} ontvangen wijkt af van ${formatMoney(i.totalIncl)}")
        }
        val referenced = mentions.keys.map { it.id }.toSet()

        // 2. Zelfde bedrag én herkenbare klantnaam: oudste factuur krijgt de oudste bijschrijving.
        fun sameAmount(i: Invoice) = credits.filter { c -> c.id !in used && c.id !in referenced &&
            c.id !in i.rejectedTransactions && c.amount.compareTo(i.totalIncl) == 0 && c.date >= i.date.toString() }
        invoices.filter { it.id !in result }.sortedWith(compareBy<Invoice> { it.date }.thenBy { it.number }).forEach { i ->
            sameAmount(i).firstOrNull { customerNameMatches(i, it) }?.let {
                used += it.id
                result[i.id] = MatchResult(likely = it, candidates = listOf(it), reason = "Zelfde bedrag en klantnaam, zonder factuurnummer")
            }
        }

        // 3. Rest staat open; bijschrijvingen met hetzelfde bedrag zijn alleen een suggestie.
        invoices.filter { it.id !in result }.forEach { i ->
            val candidates = sameAmount(i).take(3)
            result[i.id] = MatchResult(candidates = candidates, reason = if (candidates.isEmpty()) "Geen passende bijschrijving gevonden"
                else "Bijschrijving met hetzelfde bedrag gevonden, maar zonder factuurnummer of klantnaam")
        }
        return result
    }
}
