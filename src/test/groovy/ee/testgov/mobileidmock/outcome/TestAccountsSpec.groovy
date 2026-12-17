package ee.testgov.mobileidmock.outcome

import ee.testgov.mobileidmock.demo.Persona
import spock.lang.Specification

class TestAccountsSpec extends Specification {

    def "an account is the pair of phone number and identity number"() {
        given:
        def engine = new OutcomeEngine(new TestAccounts())

        expect:
        engine.resolve("+37200900001", "30001010015").get().endResult() == EndResult.OK
        engine.resolve("+37200900001", "30001010070").empty   // another account's code
        engine.resolve("+37200900007", "30001010015").empty   // another account's phone
    }

    def "a registry that is given accounts to start with has them under the labels A1, A2 and goes back to them when it is reset"() {
        given: "two accounts by the rule with a number above 11, and another result for account 07 of Estonia"
        def accounts = new TestAccounts([
                new TestAccounts.Start("+37200900012", "30001010124", EndResult.OK, "MARI", "TAMM", "community-other"),
                new TestAccounts.Start("+37000900013", "3000101513" + TestAccounts.checkDigit("3000101513"), EndResult.TIMEOUT, TestAccounts.GIVEN_NAME, TestAccounts.SURNAME),
                new TestAccounts.Start("+37200900007", "30001010070", EndResult.SIM_ERROR, TestAccounts.GIVEN_NAME, TestAccounts.SURNAME)])
        def atStart = accounts.listed()

        expect:
        atStart.size() == 24
        atStart*.label().drop(22) == ["A1 EE", "A2 LT"]
        atStart*.ca().drop(22) == ["community-other", null]
        atStart.take(22).every { it.ca() == null }
        accounts.find("+37200900007", "30001010070").get().endResult() == EndResult.SIM_ERROR
        accounts.builtIn("+37200900007", "30001010070").get().endResult() == EndResult.USER_CANCELLED

        when: "everything it started with is undone and an account is added"
        accounts.remove("+37200900012", "30001010124")
        accounts.remove("+37200900007", "30001010070")
        accounts.put("+37200900014", "3000101014" + TestAccounts.checkDigit("3000101014"), EndResult.OK, "A", "B")
        def reset = accounts.reset()

        then:
        accounts.listed() == atStart
        reset.left() == atStart
        [reset.removed(), reset.setBack(), reset.started()] == [2, 0, 3]

        and: "the label of the next added account goes on counting"
        accounts.put("+37200900014", "3000101014" + TestAccounts.checkDigit("3000101014"), EndResult.OK, "A", "B").label() == "A4 EE"
    }

    def "account #number is #phone / #code in #country and ends as #result"() {
        when:
        def resolution = new OutcomeEngine(new TestAccounts()).resolve(phone, code).get()

        then:
        resolution.endResult() == result
        resolution.country() == country
        resolution.givenName() == TestAccounts.GIVEN_NAME
        resolution.surname() == TestAccounts.SURNAME

        where:
        number | phone          | code          | country || result
        "01"   | "+37200900001" | "30001010015" | "EE"    || EndResult.OK
        "04"   | "+37200900004" | "30001010048" | "EE"    || EndResult.OK
        "05"   | "+37200900005" | "30001010059" | "EE"    || EndResult.NOT_MID_CLIENT
        "06"   | "+37200900006" | "30001010060" | "EE"    || EndResult.DELIVERY_ERROR
        "07"   | "+37200900007" | "30001010070" | "EE"    || EndResult.USER_CANCELLED
        "08"   | "+37200900008" | "30001010081" | "EE"    || EndResult.SIGNATURE_HASH_MISMATCH
        "09"   | "+37200900009" | "30001010092" | "EE"    || EndResult.SIM_ERROR
        "10"   | "+37200900010" | "30001010102" | "EE"    || EndResult.PHONE_ABSENT
        "11"   | "+37200900011" | "30001010113" | "EE"    || EndResult.TIMEOUT
        "01"   | "+37000900001" | "30001015011" | "LT"    || EndResult.OK
        "07"   | "+37000900007" | "30001015077" | "LT"    || EndResult.USER_CANCELLED
        "11"   | "+37000900011" | "30001015112" | "LT"    || EndResult.TIMEOUT
    }

    def "every result has an Estonian and a Lithuanian account"() {
        given:
        def byResult = new TestAccounts().all().groupBy { it.endResult() }

        expect:
        byResult.keySet() == EndResult.values() as Set
        byResult.every { result, accounts -> accounts*.phoneNumber().any { it.startsWith("+372") } && accounts*.phoneNumber().any { it.startsWith("+370") } }
    }

    def "the accounts are test data in a valid form: #account.phoneNumber / #account.nationalIdentityNumber"() {
        expect: "a national number that starts with 0, which no subscriber has"
        account.phoneNumber() ==~ /\+37[02]0\d{7}/

        and: "a personal code of someone born on 1 January 1900, with its check digit"
        account.nationalIdentityNumber() ==~ /3000101\d{4}/
        account.nationalIdentityNumber()[10] as int == TestAccounts.checkDigit(account.nationalIdentityNumber()[0..9])

        where:
        account << new TestAccounts().all()
    }

    def "the check digit is the personal code's: #code"() {
        expect:
        TestAccounts.checkDigit(code[0..9]) == code[10] as int

        where: "codes whose first sum gives the digit, gives 10, and gives 10 twice"
        code << ["30001010015", "30001015112", "30001010060"]
    }

    def "no account is a test number of DEMO, and no two accounts share a phone or an identity number"() {
        given:
        def accounts = new TestAccounts().all()
        def onDemo = Persona.values()*.onDemo

        expect:
        accounts.every { account -> !(account.phoneNumber() in onDemo*.phoneNumber) && !(account.nationalIdentityNumber() in onDemo*.nationalIdentityNumber) }
        accounts*.phoneNumber().toSet().size() == accounts.size()
        accounts*.nationalIdentityNumber().toSet().size() == accounts.size()
    }
}
