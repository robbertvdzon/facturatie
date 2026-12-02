package nl.vdzon.facturatie.invoices

import com.fasterxml.jackson.databind.ObjectMapper
import com.fasterxml.jackson.module.kotlin.readValue
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.jdbc.core.RowMapper
import org.springframework.stereotype.Repository
import java.sql.Date
import java.sql.Timestamp
import java.time.Instant
import java.time.LocalDate

@Repository
class InvoiceRepository(private val jdbc: JdbcTemplate, private val json: ObjectMapper) {
    // De originele PDF wordt alleen op verzoek geladen; de lijst vraagt alleen of hij er is.
    private val columns = """id, owner, invoice_number, definitive, invoice_date, due_date, contact_id, customer_name,
        customer_contact, customer_address, customer_postcode, customer_city, customer_country, customer_email,
        description, lines, notes, total_excl, total_vat, total_incl, credit_for, paid_on, paid_source,
        paid_transaction_id, paid_note, rejected_transactions, sent_at, source, external_id,
        (original_pdf is not null) as has_pdf"""

    private val mapper = RowMapper { rs, _ ->
        Invoice(
            id = rs.getString("id"), owner = rs.getString("owner"), number = rs.getString("invoice_number"),
            definitive = rs.getBoolean("definitive"), date = rs.getDate("invoice_date").toLocalDate(),
            dueDate = rs.getDate("due_date").toLocalDate(), contactId = rs.getString("contact_id"),
            customerName = rs.getString("customer_name"), customerContact = rs.getString("customer_contact"),
            customerAddress = rs.getString("customer_address"), customerPostcode = rs.getString("customer_postcode"),
            customerCity = rs.getString("customer_city"), customerCountry = rs.getString("customer_country"),
            customerEmail = rs.getString("customer_email"), description = rs.getString("description"),
            lines = json.readValue(rs.getString("lines")), notes = rs.getString("notes"),
            totalExcl = rs.getBigDecimal("total_excl"), totalVat = rs.getBigDecimal("total_vat"),
            totalIncl = rs.getBigDecimal("total_incl"), creditFor = rs.getString("credit_for"),
            paidOn = rs.getDate("paid_on")?.toLocalDate(), paidSource = rs.getString("paid_source"),
            paidTransactionId = rs.getString("paid_transaction_id"), paidNote = rs.getString("paid_note"),
            rejectedTransactions = rs.getString("rejected_transactions").split(",").filter { it.isNotBlank() },
            sentAt = rs.getTimestamp("sent_at")?.toInstant()?.toString(), source = rs.getString("source"),
            externalId = rs.getString("external_id"), hasOriginalPdf = rs.getBoolean("has_pdf"),
        )
    }

    fun list(owner: String): List<Invoice> = jdbc.query(
        "select $columns from invoice where owner = ? order by invoice_date desc, invoice_number desc, created_at desc",
        mapper, owner)

    fun listAll(): List<Invoice> =
        jdbc.query("select $columns from invoice order by invoice_date desc, invoice_number desc", mapper)

    fun find(owner: String, id: String): Invoice? =
        jdbc.query("select $columns from invoice where owner = ? and id = ?", mapper, owner, id).firstOrNull()

    fun findByNumber(owner: String, number: String): Invoice? =
        jdbc.query("select $columns from invoice where owner = ? and invoice_number = ?", mapper, owner, number).firstOrNull()

    fun originalPdf(owner: String, id: String): ByteArray? = jdbc.query(
        "select original_pdf from invoice where owner = ? and id = ?", { rs, _ -> rs.getBytes(1) }, owner, id).firstOrNull()

    fun save(i: Invoice, originalPdf: ByteArray? = null) {
        val now = Timestamp.from(Instant.now())
        val args = arrayOf<Any?>(i.number, i.definitive, Date.valueOf(i.date), Date.valueOf(i.dueDate), i.contactId,
            i.customerName, i.customerContact, i.customerAddress, i.customerPostcode, i.customerCity, i.customerCountry,
            i.customerEmail, i.description.take(500), json.writeValueAsString(i.lines), i.notes, i.totalExcl, i.totalVat,
            i.totalIncl, i.creditFor, i.paidOn?.let(Date::valueOf), i.paidSource, i.paidTransactionId,
            i.paidNote.take(500), i.rejectedTransactions.joinToString(","), i.sentAt?.let { Timestamp.from(Instant.parse(it)) },
            i.source, i.externalId, now)
        val updated = jdbc.update(
            """update invoice set invoice_number=?, definitive=?, invoice_date=?, due_date=?, contact_id=?, customer_name=?,
               customer_contact=?, customer_address=?, customer_postcode=?, customer_city=?, customer_country=?,
               customer_email=?, description=?, lines=?, notes=?, total_excl=?, total_vat=?, total_incl=?, credit_for=?,
               paid_on=?, paid_source=?, paid_transaction_id=?, paid_note=?, rejected_transactions=?, sent_at=?, source=?,
               external_id=?, updated_at=? where owner=? and id=?""", *args, i.owner, i.id)
        if (updated == 0) jdbc.update(
            """insert into invoice (invoice_number, definitive, invoice_date, due_date, contact_id, customer_name,
               customer_contact, customer_address, customer_postcode, customer_city, customer_country, customer_email,
               description, lines, notes, total_excl, total_vat, total_incl, credit_for, paid_on, paid_source,
               paid_transaction_id, paid_note, rejected_transactions, sent_at, source, external_id, updated_at, owner, id,
               created_at) values (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)""",
            *args, i.owner, i.id, now)
        if (originalPdf != null) jdbc.update("update invoice set original_pdf = ? where owner = ? and id = ?",
            originalPdf, i.owner, i.id)
    }

    fun delete(owner: String, id: String) {
        jdbc.update("delete from invoice where owner = ? and id = ?", owner, id)
    }

    /** Hoogste volgnummer (laatste vier cijfers) van de definitieve facturen in dit jaar. */
    fun numbersInYear(owner: String, year: Int): List<String> = jdbc.queryForList(
        "select invoice_number from invoice where owner = ? and invoice_number like ?", String::class.java, owner, "$year%")

    fun owners(): List<String> = jdbc.queryForList("select distinct owner from invoice", String::class.java)

    @Suppress("unused")
    fun firstDate(owner: String): LocalDate? = jdbc.query("select min(invoice_date) from invoice where owner = ?",
        { rs, _ -> rs.getDate(1)?.toLocalDate() }, owner).firstOrNull()
}
