package ee.testgov.mobileidmock.demo

/**
 * The one comparison of a service's answers with a fixture, used for the mock (every build) and for DEMO
 * ({@code demoSync}). Per exchange: the status; the body; the headers of {@link #COMPARED_HEADERS}; the
 * facts of the signature; the profile of the certificate.
 *
 * <p>The body of a {@link Fixtures#RAW raw} fixture is compared as text, that is byte for byte, after
 * both sides were reduced to the same placeholders. The body of a {@link Fixtures#PARSED parsed} fixture
 * is a tree, and the answer is read into a tree and compared with it member by member in order: names,
 * order, null against absent and every value that is not a placeholder. Such a fixture has no headers,
 * so none are compared.
 */
class Comparison {

    /**
     * The response headers that are compared, by lower-case name. Everything else is recorded by the
     * harvest and left alone: {@code date} differs by the second, {@code content-length} and
     * {@code transfer-encoding} follow from the body and from how it was sent, and the rest belongs to
     * whatever stands in front of DEMO, not to the API.
     */
    static final List<String> COMPARED_HEADERS = ["content-type"]

    /**
     * @param issuersOwn whether the certificate has to be the fixture's CA's: true for DEMO itself, false
     *                   for the mock, whose certificates come from another CA
     *                   (see {@link CertificateProfile#withoutIssuersOwn})
     * @return what differs, one line each; empty when the answers are the fixture's
     */
    static List<String> differences(Map fixture, List<Map> actual, boolean issuersOwn) {
        List<Map> expected = fixture.exchanges as List<Map>
        if (expected.size() != actual.size()) {
            return ["${expected.size()} exchanges expected, ${actual.size()} made".toString()]
        }
        List<String> differences = []
        expected.eachWithIndex { Map exchange, int i ->
            def where = "${exchange.request.method} ${exchange.request.path}"
            def report = { String what, Object was, Object is -> differences << "${where}: ${what}\n      fixture ${was}\n      answer  ${is}".toString() }
            Map then = exchange.response as Map
            Map now = actual[i].response as Map

            if (then.status != now.status) {
                report("status", then.status, now.status)
            }
            if (fixture.form == Fixtures.RAW || then.body instanceof String) {
                if (then.body != now.body) {
                    report("body, as text", then.body, now.body)
                }
            } else {
                String tree = Template.JSON.writeValueAsString(then.body)
                String read = Template.object(now.body as String)?.toString()
                if (tree != read) {
                    report("body, as parsed", tree, read ?: now.body)
                }
            }
            if (fixture.form == Fixtures.RAW) {
                COMPARED_HEADERS.each { name ->
                    if (then.headers[name] != now.headers[name]) {
                        report("header ${name}", then.headers[name], now.headers[name])
                    }
                }
            }

            Map thenFacts = (exchange.facts ?: [:]) as Map
            Map nowFacts = (actual[i].facts ?: [:]) as Map
            if (thenFacts.signature != nowFacts.signature) {
                report("signature", thenFacts.signature, nowFacts.signature)
            }
            if (thenFacts.certificate != null && nowFacts.certificate != null) {
                def profiles = [thenFacts.certificate, nowFacts.certificate].collect {
                    issuersOwn ? it as Map : CertificateProfile.withoutIssuersOwn(it as Map)
                }
                CertificateProfile.differences(profiles[0], profiles[1]).each { report("certificate", it, "") }
            } else if (thenFacts.certificate != nowFacts.certificate) {
                report("certificate", thenFacts.certificate ? "one" : "none", nowFacts.certificate ? "one" : "none")
            }
        }
        differences
    }
}
