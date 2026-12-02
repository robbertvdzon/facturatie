package nl.vdzon.facturatie.contacts

import nl.vdzon.facturatie.auth.AuthService
import org.springframework.http.HttpStatus
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.stereotype.Repository
import org.springframework.web.bind.annotation.DeleteMapping
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.PathVariable
import org.springframework.web.bind.annotation.PostMapping
import org.springframework.web.bind.annotation.PutMapping
import org.springframework.web.bind.annotation.RequestBody
import org.springframework.web.bind.annotation.RequestHeader
import org.springframework.web.bind.annotation.RequestMapping
import org.springframework.web.bind.annotation.RestController
import org.springframework.web.server.ResponseStatusException
import java.sql.Timestamp
import java.time.Instant
import java.util.UUID

data class Contact(
    val id: String = "",
    val companyName: String = "",
    val contactName: String = "",
    val address: String = "",
    val postcode: String = "",
    val city: String = "",
    val country: String = "",
    val email: String = "",
    val vatNumber: String = "",
    val kvkNumber: String = "",
    /** Id in het bronsysteem (Rompslomp), zodat een tweede import niets dubbel aanmaakt. */
    val externalId: String = "",
) {
    val displayName get() = companyName.ifBlank { contactName }
}

@Repository
class ContactRepository(private val jdbc: JdbcTemplate) {
    private val mapper = org.springframework.jdbc.core.RowMapper { rs, _ ->
        Contact(rs.getString("id"), rs.getString("company_name"), rs.getString("contact_name"), rs.getString("address"),
            rs.getString("postcode"), rs.getString("city"), rs.getString("country"), rs.getString("email"),
            rs.getString("vat_number"), rs.getString("kvk_number"), rs.getString("external_id"))
    }

    fun list(owner: String): List<Contact> =
        jdbc.query("select * from contact where owner = ? order by lower(company_name), lower(contact_name)", mapper, owner)

    fun find(owner: String, id: String): Contact? =
        jdbc.query("select * from contact where owner = ? and id = ?", mapper, owner, id).firstOrNull()

    fun findByExternalId(owner: String, externalId: String): Contact? = if (externalId.isBlank()) null else
        jdbc.query("select * from contact where owner = ? and external_id = ?", mapper, owner, externalId).firstOrNull()

    fun save(owner: String, input: Contact): Contact {
        require(input.displayName.isNotBlank()) { "Vul een bedrijfsnaam of contactpersoon in" }
        val c = input.copy(id = input.id.ifBlank { UUID.randomUUID().toString() })
        val args = arrayOf<Any>(c.companyName.trim(), c.contactName.trim(), c.address.trim(), c.postcode.trim(),
            c.city.trim(), c.country.trim(), c.email.trim(), c.vatNumber.trim(), c.kvkNumber.trim(), c.externalId)
        val updated = jdbc.update(
            """update contact set company_name=?, contact_name=?, address=?, postcode=?, city=?, country=?, email=?,
               vat_number=?, kvk_number=?, external_id=? where owner=? and id=?""", *args, owner, c.id)
        if (updated == 0) jdbc.update(
            """insert into contact (company_name, contact_name, address, postcode, city, country, email, vat_number,
               kvk_number, external_id, owner, id, created_at) values (?,?,?,?,?,?,?,?,?,?,?,?,?)""",
            *args, owner, c.id, Timestamp.from(Instant.now()))
        return find(owner, c.id)!!
    }

    fun delete(owner: String, id: String) {
        // Facturen houden hun eigen kopie van de klantgegevens; alleen de koppeling vervalt.
        jdbc.update("update invoice set contact_id = null where owner = ? and contact_id = ?", owner, id)
        jdbc.update("delete from contact where owner = ? and id = ?", owner, id)
    }
}

@RestController
@RequestMapping("/api/v1/contacts")
class ContactController(private val auth: AuthService, private val contacts: ContactRepository) {
    @GetMapping
    fun list(@RequestHeader("Authorization", required = false) header: String?) =
        mapOf("contacts" to contacts.list(auth.requireAuthorization(header)))

    @PostMapping
    fun create(@RequestHeader("Authorization", required = false) header: String?, @RequestBody contact: Contact) =
        contacts.save(auth.requireAuthorization(header), contact.copy(id = ""))

    @PutMapping("/{id}")
    fun update(@RequestHeader("Authorization", required = false) header: String?, @PathVariable id: String,
        @RequestBody contact: Contact): Contact {
        val owner = auth.requireAuthorization(header)
        val existing = contacts.find(owner, id) ?: throw ResponseStatusException(HttpStatus.NOT_FOUND, "Contact niet gevonden")
        return contacts.save(owner, contact.copy(id = id, externalId = existing.externalId))
    }

    @DeleteMapping("/{id}")
    fun delete(@RequestHeader("Authorization", required = false) header: String?, @PathVariable id: String) {
        contacts.delete(auth.requireAuthorization(header), id)
    }
}
