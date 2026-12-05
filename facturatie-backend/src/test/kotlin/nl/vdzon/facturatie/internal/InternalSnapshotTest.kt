package nl.vdzon.facturatie.internal

import nl.vdzon.facturatie.auth.AuthService
import nl.vdzon.facturatie.company.Company
import nl.vdzon.facturatie.company.CompanyRepository
import nl.vdzon.facturatie.invoices.InvoiceRepository
import nl.vdzon.facturatie.invoices.InvoiceService
import nl.vdzon.facturatie.invoices.Invoice
import nl.vdzon.facturatie.invoices.InvoiceView
import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test
import org.mockito.Mockito.*

class InternalSnapshotTest {
    @Test fun `detail leest alleen de gekozen administratie en start geen betaalmatching`() {
        val auth=mock(AuthService::class.java);val service=mock(InvoiceService::class.java)
        val repository=mock(InvoiceRepository::class.java);val companies=mock(CompanyRepository::class.java)
        val company=Company(name="Test");val invoice=mock(Invoice::class.java);val view=mock(InvoiceView::class.java)
        `when`(invoice.id).thenReturn("invoice-1");`when`(view.invoice).thenReturn(invoice)
        `when`(companies.find("owner@example.test")).thenReturn(company)
        `when`(repository.list("owner@example.test")).thenReturn(emptyList())
        `when`(service.views(emptyList(),emptyMap(),emptyList(),company)).thenReturn(listOf(view))
        val result=InternalController(auth,service,repository,companies).detail("test-token","invoice-1","owner@example.test")
        assertSame(view,result.body!!["invoice"]);assertEquals("stored-only",result.body!!["paymentStatus"])
        verify(auth).requireServiceToken("test-token");verify(repository).list("owner@example.test")
        verify(service).views(emptyList(),emptyMap(),emptyList(),company)
        verifyNoMoreInteractions(repository,service)
    }
    @Test fun `snapshot leest alleen gekozen eigenaar zonder betaalmatching of opslaan`() {
        val auth = mock(AuthService::class.java); val service = mock(InvoiceService::class.java)
        val repository = mock(InvoiceRepository::class.java); val companies = mock(CompanyRepository::class.java)
        val company = Company(name = "Test")
        `when`(companies.find("owner@example.test")).thenReturn(company)
        `when`(repository.list("owner@example.test")).thenReturn(emptyList())
        `when`(service.views(emptyList(), emptyMap(), emptyList(), company)).thenReturn(emptyList())
        val result = InternalController(auth, service, repository, companies).snapshot("test-token", listOf("owner@example.test"))
        assertEquals(200, result.statusCode.value())
        assertEquals("stored-only", result.body!!["paymentStatus"])
        verify(auth).requireServiceToken("test-token")
        verify(repository).list("owner@example.test")
        verify(service).views(emptyList(), emptyMap(), emptyList(), company)
        verifyNoMoreInteractions(repository, service)
    }
}
