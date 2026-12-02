package nl.vdzon.facturatie.bank

import com.fasterxml.jackson.databind.JsonNode
import com.fasterxml.jackson.databind.ObjectMapper
import nl.vdzon.facturatie.company.BankAccountOption
import nl.vdzon.facturatie.config.AppSecrets
import org.springframework.context.annotation.Bean
import org.springframework.context.annotation.Configuration
import java.math.BigDecimal
import java.net.URI
import java.net.URLEncoder
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.time.Duration
import java.time.Instant
import java.util.concurrent.ConcurrentHashMap

/** Een bijschrijving op een bankrekening, zoals robberts-assistent die van de bank heeft opgehaald. */
data class BankCredit(val id: String, val iban: String, val date: String, val amount: BigDecimal,
    val counterparty: String, val description: String)

/**
 * Bankgegevens komen niet rechtstreeks van de bank, maar uit de bestaande bankkoppeling van
 * robberts-assistent. Facturatie leest alleen bijschrijvingen; er wordt niets teruggeschreven.
 */
interface BankGateway {
    fun accounts(): List<BankAccountOption>
    /** Bijschrijvingen op [iban] vanaf [from] (jjjj-mm-dd). */
    fun credits(iban: String, from: String): List<BankCredit>
}

class DisabledBankGateway : BankGateway {
    override fun accounts() = emptyList<BankAccountOption>()
    override fun credits(iban: String, from: String) = emptyList<BankCredit>()
}

class AssistantBankGateway(private val baseUrl: String, private val token: String, private val mapper: ObjectMapper) : BankGateway {
    private val http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build()
    private val cache = ConcurrentHashMap<String, Pair<Instant, JsonNode>>()

    /** Korte cache: de factuurlijst vraagt bij elke keer openen de bijschrijvingen op. */
    private fun get(path: String): JsonNode {
        cache[path]?.takeIf { it.first.isAfter(Instant.now().minusSeconds(300)) }?.let { return it.second }
        val request = HttpRequest.newBuilder(URI.create(baseUrl + path)).timeout(Duration.ofSeconds(20))
            .header("X-Service-Token", token).GET().build()
        val response = http.send(request, HttpResponse.BodyHandlers.ofString())
        check(response.statusCode() == 200) { "robberts-assistent gaf status ${response.statusCode()}" }
        return mapper.readTree(response.body()).also { cache[path] = Instant.now() to it }
    }

    override fun accounts(): List<BankAccountOption> = get("/api/v1/internal/banking/accounts").path("accounts")
        .map { BankAccountOption(it.path("iban").asText(), it.path("name").asText()) }

    override fun credits(iban: String, from: String): List<BankCredit> {
        if (iban.isBlank()) return emptyList()
        fun enc(v: String) = URLEncoder.encode(v, Charsets.UTF_8)
        return get("/api/v1/internal/banking/credits?iban=${enc(iban)}&from=${enc(from)}").path("credits").map {
            BankCredit(it.path("id").asText(), it.path("iban").asText(), it.path("date").asText(),
                BigDecimal(it.path("amount").asText("0")), it.path("counterparty").asText(), it.path("description").asText())
        }
    }
}

@Configuration
class BankConfig {
    @Bean
    fun bankGateway(secrets: AppSecrets, mapper: ObjectMapper): BankGateway =
        if (secrets.bankConfigured) AssistantBankGateway(secrets.assistantBaseUrl, secrets.serviceToken, mapper)
        else DisabledBankGateway()
}
