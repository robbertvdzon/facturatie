package nl.vdzon.facturatie.internal

import nl.vdzon.facturatie.auth.AuthService
import nl.vdzon.facturatie.company.CompanyRepository
import nl.vdzon.facturatie.invoices.InvoiceRepository
import nl.vdzon.facturatie.invoices.InvoiceService
import org.springframework.http.CacheControl
import org.springframework.http.ResponseEntity
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.RequestHeader
import org.springframework.web.bind.annotation.RestController
import org.springframework.web.bind.annotation.RequestParam
import org.springframework.web.bind.annotation.PathVariable
import org.springframework.web.server.ResponseStatusException
import org.springframework.http.HttpStatus
import java.math.BigDecimal

data class InternalInvoice(val owner: String, val company: String, val number: String?, val date: String, val dueDate: String,
    val customer: String, val description: String, val totalExcl: BigDecimal, val totalIncl: BigDecimal, val status: String,
    val statusReason: String, val paidOn: String?, val late: Boolean, val id: String = "")

/**
 * Koppeling voor robberts-assistent: de facturen van álle gebruikers, alleen-lezen. Beveiligd met
 * het gedeelde geheim in `X-Service-Token`, niet met een gebruikerslogin.
 */
@RestController
class InternalController(private val auth: AuthService, private val invoices: InvoiceService,
    private val repository: InvoiceRepository, private val companies: CompanyRepository) {

    /** Zuivere leestoegang: geen bankmatching, geen save en alleen expliciet gekozen administraties. */
    @GetMapping("/api/v1/internal/invoices/snapshot")
    fun snapshot(@RequestHeader("X-Service-Token", required = false) token: String?,
        @RequestParam("owner") owners: List<String>,
        @RequestParam(defaultValue="false") includeDrafts: Boolean = false): ResponseEntity<Map<String, Any>> {
        auth.requireServiceToken(token)
        require(owners.isNotEmpty() && owners.size <= 20 && owners.all { it.isNotBlank() && it.length <= 254 })
        val rows = owners.distinct().sorted().flatMap { owner ->
            val company = companies.find(owner)
            invoices.views(repository.list(owner), company = company).filter { includeDrafts || it.invoice.definitive }.map { v ->
                val i = v.invoice
                InternalInvoice(owner, company.name.ifBlank { owner }, i.number, i.date.toString(), i.dueDate.toString(), i.customerName,
                    i.description, i.totalExcl, i.totalIncl, v.status.name, v.statusReason, i.paidOn?.toString(), v.late, i.id)
            }
        }
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(mapOf("invoices" to rows, "paymentStatus" to "stored-only"))
    }

    /** Volledige opgeslagen factuurregels/adres/btw, zonder PDF-bytes of nieuwe betaalmatching. */
    @GetMapping("/api/v1/internal/invoices/{id}/snapshot")
    fun detail(@RequestHeader("X-Service-Token", required=false) token: String?,
        @PathVariable id: String, @RequestParam owner: String): ResponseEntity<Map<String,Any>> {
        auth.requireServiceToken(token)
        require(id.matches(Regex("[A-Za-z0-9_-]{1,128}")) && owner.isNotBlank() && owner.length<=254)
        val company=companies.find(owner)
        val view=invoices.views(repository.list(owner),company=company).singleOrNull { it.invoice.id==id }
            ?: throw ResponseStatusException(HttpStatus.NOT_FOUND,"Factuur niet gevonden binnen deze administratie")
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(mapOf("invoice" to view,"paymentStatus" to "stored-only"))
    }

    @GetMapping("/api/v1/internal/invoices")
    fun invoices(@RequestHeader("X-Service-Token", required = false) token: String?): ResponseEntity<Map<String, Any>> {
        auth.requireServiceToken(token)
        val rows = repository.owners().sorted().flatMap { owner ->
            val company = companies.find(owner).name.ifBlank { owner }
            // list() werkt meteen de betaalstatus bij aan de hand van de bank.
            invoices.list(owner).invoices.filter { it.invoice.definitive }.map { v ->
                val i = v.invoice
                InternalInvoice(owner, company, i.number, i.date.toString(), i.dueDate.toString(), i.customerName,
                    i.description, i.totalExcl, i.totalIncl, v.status.name, v.statusReason, i.paidOn?.toString(), v.late)
            }
        }
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(mapOf("invoices" to rows))
    }
}
