package nl.vdzon.facturatie.auth

import nl.vdzon.facturatie.config.AppSecrets
import org.slf4j.LoggerFactory
import org.springframework.context.annotation.Bean
import org.springframework.context.annotation.Configuration
import org.springframework.http.HttpStatus
import org.springframework.stereotype.Service
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.PostMapping
import org.springframework.web.bind.annotation.RequestBody
import org.springframework.web.bind.annotation.RequestHeader
import org.springframework.web.bind.annotation.RestController
import org.springframework.web.server.ResponseStatusException
import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.time.Instant
import java.util.Base64
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

data class GoogleLoginRequest(val idToken: String = "")
data class LoginResponse(val token: String, val username: String)

@Configuration
class AuthConfig {
    @Bean
    fun googleIdTokenVerifier(secrets: AppSecrets): GoogleIdTokenVerifier =
        if (secrets.googleClientId.isBlank()) GoogleIdTokenVerifier {
            throw ResponseStatusException(HttpStatus.UNAUTHORIZED, "Google-login is niet geconfigureerd")
        } else NimbusGoogleIdTokenVerifier(secrets.googleClientId)
}

/**
 * Zelfde login als robberts-assistent: de frontend levert een Google ID-token aan, de backend
 * controleert het en geeft een eigen HMAC-sessietoken (30 dagen) terug. De identiteit is het
 * e-mailadres; dat is tegelijk de eigenaar van de administratie.
 */
@Service
class AuthService(
    private val secrets: AppSecrets,
    private val googleVerifier: GoogleIdTokenVerifier,
) {
    private val logger = LoggerFactory.getLogger(javaClass)

    fun loginWithGoogle(idToken: String): LoginResponse {
        val identity = googleVerifier.verify(idToken)
        if (!identity.emailVerified) {
            throw ResponseStatusException(HttpStatus.UNAUTHORIZED, "Google-e-mailadres is niet geverifieerd")
        }
        val email = identity.email.lowercase()
        if (email !in secrets.allowedEmails) {
            logger.warn("Google-login geweigerd voor {}: niet op de allowlist", email)
            throw ResponseStatusException(HttpStatus.FORBIDDEN, "E-mailadres niet toegestaan")
        }
        val expiresAt = Instant.now().plusSeconds(60L * 60L * 24L * 30L).epochSecond
        return LoginResponse(token = token(email, expiresAt), username = email)
    }

    /**
     * Geeft de administratie waarin de aanroep werkt. Standaard is dat de eigen administratie van de
     * ingelogde gebruiker; met de header `X-Administration` kiest de app een andere. Iedere toegelaten
     * gebruiker mag in elke administratie werken (Robbert en Karen beheren elkaars facturen).
     */
    fun requireAuthorization(header: String?): String {
        val identity = requireIdentity(header)
        val request = (org.springframework.web.context.request.RequestContextHolder.getRequestAttributes()
            as? org.springframework.web.context.request.ServletRequestAttributes)?.request
        val requested = request?.getHeader("X-Administration")?.trim()?.lowercase().orEmpty()
        if (requested.isBlank() || requested == identity) return identity
        if (requested !in secrets.allowedEmails && !secrets.previewSkipGoogleAuth) {
            throw ResponseStatusException(HttpStatus.FORBIDDEN, "Geen toegang tot deze administratie")
        }
        return requested
    }

    /** Geeft het e-mailadres van de ingelogde gebruiker; 401 bij een ontbrekend of ongeldig token. */
    fun requireIdentity(header: String?): String {
        if (secrets.previewSkipGoogleAuth) return secrets.previewIdentity
        if (header == null || !header.startsWith("Bearer ")) {
            throw ResponseStatusException(HttpStatus.UNAUTHORIZED, "Missing bearer token")
        }
        val parts = runCatching {
            String(Base64.getUrlDecoder().decode(header.removePrefix("Bearer ").trim())).split(":", limit = 3)
        }.getOrNull()
        if (parts == null || parts.size != 3) {
            throw ResponseStatusException(HttpStatus.UNAUTHORIZED, "Invalid bearer token")
        }
        val email = parts[0]
        val expiresAt = parts[1].toLongOrNull()
            ?: throw ResponseStatusException(HttpStatus.UNAUTHORIZED, "Invalid bearer token")
        if (email !in secrets.allowedEmails || !constantTimeEquals(parts[2], hmac("$email:$expiresAt")) ||
            expiresAt < Instant.now().epochSecond
        ) {
            throw ResponseStatusException(HttpStatus.UNAUTHORIZED, "Invalid bearer token")
        }
        return email
    }

    /** Service-naar-service: robberts-assistent stuurt het gedeelde geheim mee in `X-Service-Token`. */
    fun requireServiceToken(header: String?) {
        if (secrets.serviceToken.length < 32 || header == null || !constantTimeEquals(header, secrets.serviceToken)) {
            throw ResponseStatusException(HttpStatus.UNAUTHORIZED, "Invalid service token")
        }
    }

    private fun constantTimeEquals(a: String, b: String): Boolean =
        MessageDigest.isEqual(a.toByteArray(StandardCharsets.UTF_8), b.toByteArray(StandardCharsets.UTF_8))

    private fun token(identity: String, expiresAt: Long): String = Base64.getUrlEncoder().withoutPadding()
        .encodeToString("$identity:$expiresAt:${hmac("$identity:$expiresAt")}".toByteArray())

    private fun hmac(value: String): String {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(secrets.rememberSecret.toByteArray(), "HmacSHA256"))
        return mac.doFinal(value.toByteArray()).joinToString("") { "%02x".format(it) }
    }
}

@RestController
class AuthController(private val authService: AuthService) {
    @PostMapping("/api/v1/auth/google")
    fun google(@RequestBody request: GoogleLoginRequest): LoginResponse = authService.loginWithGoogle(request.idToken)

    @GetMapping("/api/v1/auth/me")
    fun me(@RequestHeader("Authorization", required = false) header: String?) =
        mapOf("username" to authService.requireIdentity(header))
}
