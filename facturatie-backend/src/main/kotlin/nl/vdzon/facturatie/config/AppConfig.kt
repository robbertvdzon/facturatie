package nl.vdzon.facturatie.config

import org.springframework.context.annotation.Bean
import org.springframework.context.annotation.Configuration
import java.nio.file.Files
import java.nio.file.Path

/**
 * Alle instellingen van de app. Waarden komen uit `secrets.env` (lokaal, nooit in git) of uit
 * omgevingsvariabelen (cluster, via een SealedSecret).
 */
data class AppSecrets(
    /** HMAC-sleutel voor de eigen sessie-tokens. */
    val rememberSecret: String,
    /** OAuth-web-client-ID; audience van de Google ID-tokens. */
    val googleClientId: String,
    val allowedEmails: Set<String>,
    /** Alleen lokaal/preview: sla de Google-login over en werk als [previewIdentity]. */
    val previewSkipGoogleAuth: Boolean,
    val previewIdentity: String,
    /** Gedeeld geheim tussen facturatie en robberts-assistent (beide richtingen). */
    val serviceToken: String,
    /** Basis-URL van de robberts-assistent-backend; leeg = geen bankgegevens. */
    val assistantBaseUrl: String,
    /** Afzenderadres voor factuurmails; leeg (of geen SMTP-host) = mailen staat uit. */
    val mailFrom: String,
    val smtpHost: String,
) {
    val mailConfigured get() = smtpHost.isNotBlank() && mailFrom.isNotBlank()
    val bankConfigured get() = assistantBaseUrl.isNotBlank() && serviceToken.length >= 32
}

@Configuration
class AppConfig {
    /** Spring-properties (o.a. in tests) gaan voor op omgevingsvariabelen en `secrets.env`. */
    @Bean
    fun appSecrets(environment: org.springframework.core.env.Environment): AppSecrets = AppSecretsLoader.load(
        System.getenv() + AppSecretsLoader.keys.mapNotNull { key -> environment.getProperty(key)?.let { key to it } })
}

object AppSecretsLoader {
    val keys = listOf("FACT_REMEMBER_SECRET", "FACT_GOOGLE_CLIENT_ID", "FACT_ALLOWED_EMAILS", "FACT_PREVIEW_SKIP_GOOGLE_AUTH",
        "FACT_PREVIEW_IDENTITY", "FACT_SERVICE_TOKEN", "FACT_ASSISTANT_BASE_URL", "FACT_MAIL_FROM", "FACT_SMTP_HOST")

    fun load(env: Map<String, String> = System.getenv()): AppSecrets {
        val values = fileValues(env) + env
        fun value(key: String, default: String = "") = values[key]?.trim()?.ifBlank { null } ?: default
        val preview = value("FACT_PREVIEW_SKIP_GOOGLE_AUTH", "false").toBoolean()
        val secrets = AppSecrets(
            rememberSecret = value("FACT_REMEMBER_SECRET"),
            googleClientId = value("FACT_GOOGLE_CLIENT_ID"),
            allowedEmails = value("FACT_ALLOWED_EMAILS").split(",").map { it.trim().lowercase() }
                .filter { it.isNotBlank() }.toSet(),
            previewSkipGoogleAuth = preview,
            previewIdentity = value("FACT_PREVIEW_IDENTITY", "preview@facturatie.local").lowercase(),
            serviceToken = value("FACT_SERVICE_TOKEN"),
            assistantBaseUrl = value("FACT_ASSISTANT_BASE_URL").trimEnd('/'),
            mailFrom = value("FACT_MAIL_FROM"),
            smtpHost = value("FACT_SMTP_HOST"),
        )
        if (!preview) {
            check(secrets.rememberSecret.length >= 32) { "FACT_REMEMBER_SECRET ontbreekt of is korter dan 32 tekens" }
            check(secrets.googleClientId.isNotBlank()) { "FACT_GOOGLE_CLIENT_ID ontbreekt" }
            check(secrets.allowedEmails.isNotEmpty()) { "FACT_ALLOWED_EMAILS ontbreekt" }
        }
        return secrets
    }

    /** `secrets.env` in de repo-root (of het pad in FACT_SECRETS_FILE); omgevingsvariabelen gaan voor. */
    private fun fileValues(env: Map<String, String>): Map<String, String> {
        val candidates = listOfNotNull(env["FACT_SECRETS_FILE"], "secrets.env", "../secrets.env").map(Path::of)
        val file = candidates.firstOrNull { Files.isRegularFile(it) } ?: return emptyMap()
        return Files.readAllLines(file).map { it.trim() }
            .filter { it.isNotEmpty() && !it.startsWith("#") && it.contains("=") }
            .associate { it.substringBefore("=").trim() to it.substringAfter("=").trim().removeSurrounding("\"") }
    }
}

/** Alleen lokaal/preview: de Flutter-ontwikkelserver draait op een andere poort dan de backend. */
@Configuration
class PreviewCorsConfig(private val secrets: AppSecrets) : org.springframework.web.servlet.config.annotation.WebMvcConfigurer {
    override fun addCorsMappings(registry: org.springframework.web.servlet.config.annotation.CorsRegistry) {
        if (secrets.previewSkipGoogleAuth) {
            registry.addMapping("/api/**").allowedOriginPatterns("http://localhost:*").allowedMethods("*")
                .exposedHeaders("X-File-Name")
        }
    }
}
