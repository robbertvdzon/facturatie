package nl.vdzon.facturatie.internal

import nl.vdzon.facturatie.auth.AuthService
import nl.vdzon.facturatie.company.Company
import nl.vdzon.facturatie.company.CompanyRepository
import nl.vdzon.facturatie.invoices.InvoiceRepository
import nl.vdzon.facturatie.invoices.InvoiceService
import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test
import org.mockito.Mockito.*

class InternalSnapshotTest {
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
