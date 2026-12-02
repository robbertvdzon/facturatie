package nl.vdzon.facturatie.mail

import nl.vdzon.facturatie.company.CompanyRepository
import nl.vdzon.facturatie.config.AppSecrets
import nl.vdzon.facturatie.invoices.InvoiceRepository
import nl.vdzon.facturatie.invoices.InvoiceService
import org.springframework.beans.factory.ObjectProvider
import org.springframework.core.io.ByteArrayResource
import org.springframework.http.HttpStatus
import org.springframework.mail.javamail.JavaMailSender
import org.springframework.mail.javamail.MimeMessageHelper
import org.springframework.stereotype.Service
import org.springframework.web.server.ResponseStatusException
import java.time.Instant

/**
 * Verstuurt een factuur als PDF-bijlage. Werkt alleen als er een SMTP-server is ingesteld
 * (FACT_SMTP_HOST e.d. en FACT_MAIL_FROM); anders krijgt de gebruiker een duidelijke melding.
 */
@Service
class InvoiceMailer(
    private val secrets: AppSecrets,
    private val senderProvider: ObjectProvider<JavaMailSender>,
    private val invoices: InvoiceService,
    private val repository: InvoiceRepository,
    private val companies: CompanyRepository,
) {
    fun send(owner: String, id: String, to: String, subject: String, body: String) {
        val sender = senderProvider.ifAvailable
        if (!secrets.mailConfigured || sender == null) {
            throw ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE, "Mailen is nog niet ingesteld op de server")
        }
        val invoice = invoices.get(owner, id)
        require(invoice.definitive) { "Een concept kan niet verstuurd worden" }
        require(Regex("[^@\\s]+@[^@\\s]+\\.[^@\\s]+").matches(to.trim())) { "Ongeldig e-mailadres" }
        val (fileName, pdf) = invoices.pdf(owner, id)
        val company = companies.find(owner)
        val message = sender.createMimeMessage()
        MimeMessageHelper(message, true, "UTF-8").apply {
            setFrom(secrets.mailFrom, company.name.ifBlank { secrets.mailFrom })
            // Antwoorden en een kopie gaan naar de gebruiker zelf.
            setReplyTo(company.email.ifBlank { owner })
            setBcc(owner)
            setTo(to.trim())
            setSubject(subject.ifBlank { "Factuur ${invoice.number}" })
            setText(body)
            addAttachment(fileName, ByteArrayResource(pdf), "application/pdf")
        }
        sender.send(message)
        repository.save(invoice.copy(sentAt = Instant.now().toString()))
    }
}
