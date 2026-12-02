package nl.vdzon.facturatie.company

import nl.vdzon.facturatie.auth.AuthService
import nl.vdzon.facturatie.bank.BankGateway
import nl.vdzon.facturatie.config.AppSecrets
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.stereotype.Repository
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.PutMapping
import org.springframework.web.bind.annotation.RequestBody
import org.springframework.web.bind.annotation.RequestHeader
import org.springframework.web.bind.annotation.RequestMapping
import org.springframework.web.bind.annotation.RestController

/** De eigen onderneming van een gebruiker: afzender op de factuur plus een paar instellingen. */
data class Company(
    val name: String = "",
    val address: String = "",
    val postcode: String = "",
    val city: String = "",
    val vatNumber: String = "",
    val kvkNumber: String = "",
    val phone: String = "",
    val email: String = "",
    val iban: String = "",
    val bic: String = "",
    val paymentTermDays: Int = 30,
    /** Rekening waarop de facturen betaald worden; leeg betekent [iban]. */
    val bankIban: String = "",
    val mailSubject: String = "",
    val mailBody: String = "",
) {
    val paymentIban get() = bankIban.ifBlank { iban }.replace(" ", "").uppercase()
}

@Repository
class CompanyRepository(private val jdbc: JdbcTemplate) {
    fun find(owner: String): Company = jdbc.query("select * from company where owner = ?", { rs, _ ->
        Company(rs.getString("name"), rs.getString("address"), rs.getString("postcode"), rs.getString("city"),
            rs.getString("vat_number"), rs.getString("kvk_number"), rs.getString("phone"), rs.getString("email"),
            rs.getString("iban"), rs.getString("bic"), rs.getInt("payment_term_days"), rs.getString("bank_iban"),
            rs.getString("mail_subject"), rs.getString("mail_body"))
    }, owner).firstOrNull() ?: Company()

    fun owners(): List<String> = jdbc.queryForList("select owner from company order by owner", String::class.java)

    fun save(owner: String, c: Company): Company {
        require(c.paymentTermDays in 0..365) { "Betaaltermijn moet tussen 0 en 365 dagen liggen" }
        val args = arrayOf<Any>(c.name.trim(), c.address.trim(), c.postcode.trim(), c.city.trim(), c.vatNumber.trim(),
            c.kvkNumber.trim(), c.phone.trim(), c.email.trim(), c.iban.trim(), c.bic.trim(), c.paymentTermDays,
            c.bankIban.replace(" ", "").uppercase(), c.mailSubject.trim(), c.mailBody.trim(), owner)
        val updated = jdbc.update(
            """update company set name=?, address=?, postcode=?, city=?, vat_number=?, kvk_number=?, phone=?, email=?,
               iban=?, bic=?, payment_term_days=?, bank_iban=?, mail_subject=?, mail_body=? where owner=?""", *args)
        if (updated == 0) jdbc.update(
            """insert into company (name, address, postcode, city, vat_number, kvk_number, phone, email, iban, bic,
               payment_term_days, bank_iban, mail_subject, mail_body, owner) values (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)""", *args)
        return find(owner)
    }
}

data class BankAccountOption(val iban: String, val name: String)
data class SettingsResponse(val username: String, val company: Company, val mailConfigured: Boolean,
    val bankConfigured: Boolean, val bankAccounts: List<BankAccountOption>, val bankWarning: String?)

@RestController
@RequestMapping("/api/v1/settings")
class SettingsController(private val auth: AuthService, private val companies: CompanyRepository,
    private val bank: BankGateway, private val secrets: AppSecrets) {

    private fun response(owner: String): SettingsResponse {
        val accounts = runCatching { bank.accounts() }
        return SettingsResponse(owner, companies.find(owner), secrets.mailConfigured, secrets.bankConfigured,
            accounts.getOrDefault(emptyList()),
            if (!secrets.bankConfigured) "De bankkoppeling met Robberts assistent is niet ingesteld."
            else accounts.exceptionOrNull()?.let { "Bankrekeningen ophalen is mislukt: ${it.message}" })
    }

    @GetMapping
    fun get(@RequestHeader("Authorization", required = false) header: String?) =
        response(auth.requireAuthorization(header))

    @PutMapping("/company")
    fun save(@RequestHeader("Authorization", required = false) header: String?, @RequestBody company: Company): SettingsResponse {
        val owner = auth.requireAuthorization(header)
        companies.save(owner, company)
        return response(owner)
    }
}
