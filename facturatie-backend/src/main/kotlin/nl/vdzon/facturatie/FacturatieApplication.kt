package nl.vdzon.facturatie

import org.springframework.boot.autoconfigure.SpringBootApplication
import org.springframework.boot.runApplication
import org.springframework.http.CacheControl
import org.springframework.http.ResponseEntity
import org.springframework.scheduling.annotation.EnableScheduling
import org.springframework.web.bind.annotation.ExceptionHandler
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.RestController
import org.springframework.web.bind.annotation.RestControllerAdvice

@SpringBootApplication
@EnableScheduling
class FacturatieApplication

fun main(args: Array<String>) {
    runApplication<FacturatieApplication>(*args)
}

@RestController
class HealthController {
    @GetMapping("/healthz")
    fun health() = mapOf("status" to "ok")
}

/** Invoerfouten worden een 400 met een leesbare melding in plaats van een 500. */
@RestControllerAdvice
class ApiErrors {
    @ExceptionHandler(IllegalArgumentException::class, java.time.DateTimeException::class)
    fun invalid(ex: Exception) = ResponseEntity.badRequest().cacheControl(CacheControl.noStore())
        .body(mapOf("message" to (ex.message ?: "Ongeldige invoer")))
}
