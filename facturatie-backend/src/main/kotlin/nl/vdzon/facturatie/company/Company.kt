package nl.vdzon.facturatie.company

import nl.vdzon.facturatie.auth.AuthService
import nl.vdzon.facturatie.bank.BankGateway
import nl.vdzon.facturatie.config.AppSecrets
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.stereotype.Repository
import org.springframework.http.CacheControl
import org.springframework.http.HttpStatus
import org.springframework.http.MediaType
import org.springframework.http.ResponseEntity
import org.springframework.web.bind.annotation.DeleteMapping
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.PostMapping
import org.springframework.web.server.ResponseStatusException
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
    /**
     * Eigen tekst onder de factuur met {bedrag}, {vervaldatum}, {iban}, {nummer} en {bedrijf}; leeg
     * betekent de standaardtekst.
     */
    val paymentText: String = "",
    /** Of onder elke factuurregel "Stuksprijs: € ..." staat. */
    val showUnitPrice: Boolean = true,
) {
    val paymentIban get() = bankIban.ifBlank { iban }.replace(" ", "").uppercase()
}

@Repository
class CompanyRepository(private val jdbc: JdbcTemplate) {
    fun find(owner: String): Company = jdbc.query("select * from company where owner = ?", { rs, _ ->
        Company(rs.getString("name"), rs.getString("address"), rs.getString("postcode"), rs.getString("city"),
            rs.getString("vat_number"), rs.getString("kvk_number"), rs.getString("phone"), rs.getString("email"),
            rs.getString("iban"), rs.getString("bic"), rs.getInt("payment_term_days"), rs.getString("bank_iban"),
            rs.getString("payment_text"), rs.getBoolean("show_unit_price"))
    }, owner).firstOrNull() ?: Company()

    fun owners(): List<String> = jdbc.queryForList("select owner from company order by owner", String::class.java)

    fun save(owner: String, c: Company): Company {
        require(c.paymentTermDays in 0..365) { "Betaaltermijn moet tussen 0 en 365 dagen liggen" }
        val args = arrayOf<Any>(c.name.trim(), c.address.trim(), c.postcode.trim(), c.city.trim(), c.vatNumber.trim(),
            c.kvkNumber.trim(), c.phone.trim(), c.email.trim(), c.iban.trim(), c.bic.trim(), c.paymentTermDays,
            c.bankIban.replace(" ", "").uppercase(), c.paymentText.trim(), c.showUnitPrice, owner)
        val updated = jdbc.update(
            """update company set name=?, address=?, postcode=?, city=?, vat_number=?, kvk_number=?, phone=?, email=?,
               iban=?, bic=?, payment_term_days=?, bank_iban=?, payment_text=?, show_unit_price=? where owner=?""", *args)
        if (updated == 0) jdbc.update(
            """insert into company (name, address, postcode, city, vat_number, kvk_number, phone, email, iban, bic,
               payment_term_days, bank_iban, payment_text, show_unit_price, owner) values (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)""", *args)
        return find(owner)
    }

    /** Het briefpapier (JPEG of PNG) met het mediatype, of null als er geen is ingesteld. */
    fun background(owner: String): Pair<String, ByteArray>? = jdbc.query(
        "select background_type, background_image from company where owner = ? and background_image is not null",
        { rs, _ -> rs.getString(1) to rs.getBytes(2) }, owner).firstOrNull()

    fun saveBackground(owner: String, type: String, image: ByteArray?) {
        if (jdbc.queryForObject("select count(*) from company where owner = ?", Int::class.java, owner) == 0) save(owner, Company())
        jdbc.update("update company set background_image = ?, background_type = ? where owner = ?", image, if (image == null) "" else type, owner)
    }
}

data class Administration(val owner: String, val name: String, val own: Boolean)

/** De administraties waartussen de ingelogde gebruiker kan wisselen. */
@RestController
class AdministrationController(private val auth: AuthService, private val companies: CompanyRepository,
    private val secrets: AppSecrets) {
    @GetMapping("/api/v1/administrations")
    fun list(@RequestHeader("Authorization", required = false) header: String?): Map<String, List<Administration>> {
        val identity = auth.requireIdentity(header)
        // Elke toegelaten gebruiker heeft een administratie; lege (zonder bedrijfsnaam) tonen we alleen
        // voor de gebruiker zelf.
        val owners = (listOf(identity) + secrets.allowedEmails.sorted() +
            (if (secrets.previewSkipGoogleAuth) companies.owners() else emptyList())).distinct()
        return mapOf("administrations" to owners.map { Administration(it, companies.find(it).name, it == identity) }
            .filter { it.own || it.name.isNotBlank() }.map { if (it.name.isBlank()) it.copy(name = it.owner) else it })
    }
}

data class BankAccountOption(val iban: String, val name: String)
data class SettingsResponse(val username: String, val company: Company, val hasBackground: Boolean,
    val bankConfigured: Boolean, val bankAccounts: List<BankAccountOption>, val bankWarning: String?)

@RestController
@RequestMapping("/api/v1/settings")
class SettingsController(private val auth: AuthService, private val companies: CompanyRepository,
    private val bank: BankGateway, private val secrets: AppSecrets, private val backgrounds: BackgroundService) {

    private fun response(owner: String): SettingsResponse {
        val accounts = runCatching { bank.accounts() }
        return SettingsResponse(owner, companies.find(owner), companies.background(owner) != null, secrets.bankConfigured,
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

    /** Het briefpapier als afbeelding, voor het voorbeeld in de app. */
    @GetMapping("/background")
    fun background(@RequestHeader("Authorization", required = false) header: String?): ResponseEntity<ByteArray> {
        val (type, bytes) = companies.background(auth.requireAuthorization(header))
            ?: throw ResponseStatusException(HttpStatus.NOT_FOUND, "Geen briefpapier ingesteld")
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).contentType(MediaType.parseMediaType(type)).body(bytes)
    }

    /** Nieuw briefpapier: de afbeelding zelf als request-body (JPEG of PNG, hooguit 8 MB). */
    @PutMapping("/background")
    fun saveBackground(@RequestHeader("Authorization", required = false) header: String?,
        @RequestHeader("Content-Type", required = false) contentType: String?, @RequestBody image: ByteArray): SettingsResponse {
        val owner = auth.requireAuthorization(header)
        companies.saveBackground(owner, imageType(image), image)
        return response(owner)
    }

    @DeleteMapping("/background")
    fun deleteBackground(@RequestHeader("Authorization", required = false) header: String?): SettingsResponse {
        val owner = auth.requireAuthorization(header)
        companies.saveBackground(owner, "", null)
        return response(owner)
    }

    /** Neemt het briefpapier over uit de nieuwste factuur die uit Rompslomp is geïmporteerd. */
    @PostMapping("/background/from-import")
    fun backgroundFromImport(@RequestHeader("Authorization", required = false) header: String?): SettingsResponse {
        val owner = auth.requireAuthorization(header)
        backgrounds.adoptFromImport(owner)
        return response(owner)
    }
}

/** Herkent JPEG en PNG aan de eerste bytes; al het andere wordt geweigerd. */
fun imageType(image: ByteArray): String {
    require(image.size in 100..8_000_000) { "De afbeelding moet kleiner zijn dan 8 MB" }
    return when {
        image[0] == 0xFF.toByte() && image[1] == 0xD8.toByte() -> "image/jpeg"
        image[0] == 0x89.toByte() && image[1] == 'P'.code.toByte() && image[2] == 'N'.code.toByte() -> "image/png"
        else -> throw IllegalArgumentException("Kies een JPEG- of PNG-afbeelding")
    }
}

/** Haalt het briefpapier uit een bestaande factuur-PDF: Rompslomp zet het er als één paginagrote JPEG in. */
@org.springframework.stereotype.Service
class BackgroundService(private val companies: CompanyRepository, private val jdbc: JdbcTemplate) {
    fun adoptFromImport(owner: String): Boolean {
        val pdf = jdbc.query(
            """select original_pdf from invoice where owner = ? and original_pdf is not null
               order by invoice_date desc, invoice_number desc limit 1""", { rs, _ -> rs.getBytes(1) }, owner).firstOrNull()
            ?: return false
        // De tekst van dezelfde factuur vertelt ook of de stuksprijs getoond wordt en wat de betaaltekst is.
        runCatching {
            val text = text(pdf)
            val company = companies.find(owner)
            companies.save(owner, company.copy(showUnitPrice = "Stuksprijs" in text.replace(Regex("\\s+"), ""),
                paymentText = company.paymentText.ifBlank { paymentTemplate(text).orEmpty() }))
        }
        val image = extract(pdf)
        if (image != null) companies.saveBackground(owner, "image/jpeg", image)
        return image != null
    }

    companion object {
        fun text(pdf: ByteArray): String {
            val reader = com.lowagie.text.pdf.PdfReader(pdf)
            try {
                return com.lowagie.text.pdf.parser.PdfTextExtractor(reader).getTextFromPage(1)
            } finally {
                reader.close()
            }
        }

        /**
         * Leidt de betaaltekst af uit een bestaande Rompslomp-factuur. Rompslomp gebruikt een vaste zin;
         * het enige eigen deel is de tenaamstelling na "t.n.v.". De tekstextractie zet spaties in het
         * eerste woord van elke regel, dus de herkenning negeert witruimte. Null als de zin er niet staat.
         */
        fun paymentTemplate(text: String): String? {
            val compact = text.replace(Regex("\\s+"), "")
            if ("Gelieveditbedragvan" !in compact || "oprekeningnummer:" !in compact) return null
            val holder = Regex("t\\.n\\.v\\.\\s*(.+?)\\s*o\\.v\\.v\\.").find(text)?.groupValues?.get(1)?.trim() ?: return null
            return nl.vdzon.facturatie.invoices.DEFAULT_PAYMENT_TEXT.replace("{bedrijf}", holder)
        }

        /** De grootste JPEG met de verhoudingen van een staande A4, of null. */
        fun extract(pdf: ByteArray): ByteArray? {
            val reader = com.lowagie.text.pdf.PdfReader(pdf)
            try {
                return (1 until reader.xrefSize).mapNotNull { reader.getPdfObject(it) as? com.lowagie.text.pdf.PRStream }
                    .filter { it.get(com.lowagie.text.pdf.PdfName.SUBTYPE) == com.lowagie.text.pdf.PdfName.IMAGE &&
                        it.get(com.lowagie.text.pdf.PdfName.FILTER) == com.lowagie.text.pdf.PdfName.DCTDECODE }
                    .filter {
                        val width = it.getAsNumber(com.lowagie.text.pdf.PdfName.WIDTH)?.floatValue() ?: 0f
                        val height = it.getAsNumber(com.lowagie.text.pdf.PdfName.HEIGHT)?.floatValue() ?: 0f
                        width >= 600 && height > 0 && width / height in 0.68f..0.74f
                    }
                    .map { com.lowagie.text.pdf.PdfReader.getStreamBytesRaw(it) }
                    .filter { it.size <= 8_000_000 }.maxByOrNull { it.size }
            } finally {
                reader.close()
            }
        }
    }
}
