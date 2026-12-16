package ee.testgov.mobileidmock

import com.fasterxml.jackson.databind.ObjectMapper
import com.fasterxml.jackson.databind.SerializationFeature

import java.nio.file.Files
import java.nio.file.Path

/**
 * Exports the generated OpenAPI spec to a committed `docs/openapi.json` so API changes show up in
 * diffs. Output is pretty-printed with sorted keys for stable diffs; it refreshes on every build.
 */
class OpenApiExportSpec extends MockSpec {

    def "exports the generated OpenAPI spec to docs/openapi.json"() {
        given:
        startMock()

        when:
        def response = http().get("/openapi.json")
        def mapper = new ObjectMapper()
                .enable(SerializationFeature.INDENT_OUTPUT)
                .enable(SerializationFeature.ORDER_MAP_ENTRIES_BY_KEYS)
        def spec = mapper.readTree(response.body().asString())
        def out = Path.of("docs", "openapi.json")
        Files.createDirectories(out.parent)
        Files.writeString(out, mapper.writeValueAsString(spec) + "\n")

        then:
        response.statusCode() == 200
        spec.get("info").get("title").asText() == "mobile-id-mock"
        spec.get("paths").fieldNames().toSet() == ["/health", "/metrics", "/mid-api/version", "/mid-api/certificate", "/mid-api/signature",
                                                   "/mid-api/signature/session/{sessionId}", "/mid-api/authentication",
                                                   "/mid-api/authentication/session/{sessionId}",
                                                   "/admin/accounts", "/admin/accounts/reset",
                                                   "/admin/accounts/{nationalIdentityNumber}/{phoneNumber}"] as Set
        Files.exists(out)
    }
}
