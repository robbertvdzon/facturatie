package nl.vdzon.facturatie.invoices

import nl.vdzon.facturatie.auth.AuthService
import org.springframework.http.CacheControl
import org.springframework.http.ContentDisposition
import org.springframework.http.HttpHeaders
import org.springframework.http.MediaType
import org.springframework.http.ResponseEntity
import org.springframework.web.bind.annotation.DeleteMapping
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.PathVariable
import org.springframework.web.bind.annotation.PostMapping
import org.springframework.web.bind.annotation.PutMapping
import org.springframework.web.bind.annotation.RequestBody
import org.springframework.web.bind.annotation.RequestHeader
import org.springframework.web.bind.annotation.RequestMapping
import org.springframework.web.bind.annotation.RequestParam
import org.springframework.web.bind.annotation.RestController
import java.time.LocalDate

data class PaymentRequest(val action: String = "", val date: String? = null, val transactionId: String = "", val note: String? = null)
data class BulkPaymentRequest(val ids: List<String> = emptyList(), val action: String = "", val date: String? = null)
data class IdsRequest(val ids: List<String> = emptyList())

@RestController
@RequestMapping("/api/v1/invoices")
class InvoiceController(private val auth: AuthService, private val invoices: InvoiceService) {
    private fun <T> ok(body: T) = ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(body)

    private fun file(name: String, type: MediaType, bytes: ByteArray) = ResponseEntity.ok()
        .cacheControl(CacheControl.noStore()).contentType(type)
        .header(HttpHeaders.CONTENT_DISPOSITION, ContentDisposition.attachment().filename(name, Charsets.UTF_8).build().toString())
        .header("X-File-Name", java.net.URLEncoder.encode(name, Charsets.UTF_8).replace("+", "%20"))
        .body(bytes)

    @GetMapping
    fun list(@RequestHeader("Authorization", required = false) header: String?) =
        ok(invoices.list(auth.requireAuthorization(header)))

    @GetMapping("/next-number")
    fun nextNumber(@RequestHeader("Authorization", required = false) header: String?, @RequestParam(required = false) date: String?) =
        mapOf("number" to invoices.nextNumber(auth.requireAuthorization(header), date?.let(LocalDate::parse) ?: LocalDate.now()))

    @GetMapping("/{id}")
    fun get(@RequestHeader("Authorization", required = false) header: String?, @PathVariable id: String) =
        ok(invoices.view(auth.requireAuthorization(header), id))

    @PostMapping
    fun create(@RequestHeader("Authorization", required = false) header: String?, @RequestBody input: InvoiceInput) =
        ok(invoices.create(auth.requireAuthorization(header), input))

    @PutMapping("/{id}")
    fun update(@RequestHeader("Authorization", required = false) header: String?, @PathVariable id: String,
        @RequestBody input: InvoiceInput) = ok(invoices.update(auth.requireAuthorization(header), id, input))

    @DeleteMapping("/{id}")
    fun delete(@RequestHeader("Authorization", required = false) header: String?, @PathVariable id: String) {
        invoices.delete(auth.requireAuthorization(header), id)
    }

    @PostMapping("/{id}/finalize")
    fun finalize(@RequestHeader("Authorization", required = false) header: String?, @PathVariable id: String) =
        ok(invoices.finalize(auth.requireAuthorization(header), id))

    @PostMapping("/{id}/copy")
    fun copy(@RequestHeader("Authorization", required = false) header: String?, @PathVariable id: String) =
        ok(invoices.copy(auth.requireAuthorization(header), id))

    @PostMapping("/{id}/credit")
    fun credit(@RequestHeader("Authorization", required = false) header: String?, @PathVariable id: String) =
        ok(invoices.credit(auth.requireAuthorization(header), id))

    @PutMapping("/{id}/payment")
    fun payment(@RequestHeader("Authorization", required = false) header: String?, @PathVariable id: String,
        @RequestBody request: PaymentRequest): ResponseEntity<InvoiceView> {
        val owner = auth.requireAuthorization(header)
        invoices.decide(owner, id, request.action, request.date, request.transactionId, request.note)
        return ok(invoices.view(owner, id))
    }

    /** Meerdere facturen tegelijk als (on)betaald markeren; zonder datum geldt de vervaldatum. */
    @PostMapping("/payment-bulk")
    fun bulkPayment(@RequestHeader("Authorization", required = false) header: String?,
        @RequestBody request: BulkPaymentRequest): ResponseEntity<InvoiceListResponse> {
        val owner = auth.requireAuthorization(header)
        require(request.action == "PAID" || request.action == "UNPAID") { "Onbekende actie" }
        request.ids.distinct().forEach { id ->
            val invoice = invoices.get(owner, id)
            if (!invoice.definitive || invoice.totalIncl.signum() <= 0) return@forEach
            if (request.action == "PAID" && invoice.paidOn != null) return@forEach
            invoices.decide(owner, id, request.action, request.date?.takeIf { it.isNotBlank() } ?: invoice.dueDate.toString(), "",
                if (request.date.isNullOrBlank()) "Als betaald gemarkeerd; betaaldatum onbekend (vervaldatum gebruikt)" else null)
        }
        return ok(invoices.list(owner))
    }

    @GetMapping("/{id}/pdf")
    fun pdf(@RequestHeader("Authorization", required = false) header: String?, @PathVariable id: String,
        @RequestParam(required = false, defaultValue = "false") generated: Boolean): ResponseEntity<ByteArray> {
        val (name, bytes) = invoices.pdf(auth.requireAuthorization(header), id, generated)
        return file(name, MediaType.APPLICATION_PDF, bytes)
    }

    @PostMapping("/zip")
    fun zip(@RequestHeader("Authorization", required = false) header: String?, @RequestBody request: IdsRequest) =
        file("Facturen.zip", MediaType.parseMediaType("application/zip"), invoices.zip(auth.requireAuthorization(header), request.ids))

    @GetMapping("/overview")
    fun overview(@RequestHeader("Authorization", required = false) header: String?, @RequestParam(required = false) year: Int?) =
        ok(invoices.overview(auth.requireAuthorization(header), year))

    @GetMapping("/overview.csv")
    fun overviewCsv(@RequestHeader("Authorization", required = false) header: String?, @RequestParam year: Int) =
        file("Jaaroverzicht $year.csv", MediaType.parseMediaType("text/csv;charset=UTF-8"),
            // BOM, zodat Excel de tekens goed leest.
            ("﻿" + invoices.overviewCsv(auth.requireAuthorization(header), year)).toByteArray(Charsets.UTF_8))
}

@RestController
class BankOverviewController(private val auth: AuthService, private val invoices: InvoiceService) {
    @GetMapping("/api/v1/bank")
    fun overview(@RequestHeader("Authorization", required = false) header: String?) = ResponseEntity.ok()
        .cacheControl(CacheControl.noStore()).body(invoices.bankOverview(auth.requireAuthorization(header)))
}
