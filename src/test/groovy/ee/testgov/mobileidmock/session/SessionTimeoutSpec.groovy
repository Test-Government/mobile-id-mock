package ee.testgov.mobileidmock.session

import ee.testgov.mobileidmock.http.BadRequestException
import spock.lang.Specification

/**
 * timeoutMs: default 10000, a whole number brought into 1000..120000, anything else refused. The bounds
 * are SK's documentation's and DEMO's (fixture long-poll-bounds); the spellings of a number are the mock's.
 */
class SessionTimeoutSpec extends Specification {

    def "#raw resolves to #expected ms"() {
        expect:
        SessionService.clampTimeout(raw) == expected

        where:
        raw                      || expected
        null                     || 10000L       // omitted -> default
        ""                       || 10000L
        "   "                    || 10000L
        "5000"                   || 5000L
        " 5000 "                 || 5000L        // a + in a query string arrives as a space
        "+5000"                  || 5000L
        "0"                      || 1000L        // below min -> clamped up
        "-1"                     || 1000L
        "999"                    || 1000L
        "1000"                   || 1000L
        "120000"                 || 120000L
        "200000"                 || 120000L      // above max -> clamped down
        "9223372036854775808"    || 120000L      // beyond a long: still a number, still clamped
        "-9223372036854775809"   || 1000L
        "1" + "0" * 400          || 120000L
    }

    def "#raw is not a whole number and is rejected"() {
        when:
        SessionService.clampTimeout(raw)

        then:
        thrown(BadRequestException)

        where:
        raw << ["abc", "1000ms", "1e3", "1000.0", "0x10", "+", "-", "10 00", "١٠٠٠"]
    }
}
