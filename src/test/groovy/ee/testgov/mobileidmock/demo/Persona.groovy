package ee.testgov.mobileidmock.demo

import ee.testgov.mobileidmock.outcome.EndResult
import ee.testgov.mobileidmock.outcome.TestAccounts

/**
 * Who a case is about. A case names a persona, never a person: the persona says which of SK's test
 * numbers provokes the case on DEMO and which of the mock's own accounts stands for it in the replay.
 * This list is the only place where SK's test numbers live (SK's wiki, "Test number for automated
 * testing in DEMO"); no fixture and no comparison carries them.
 */
enum Persona {

    /** OK on DEMO, by the chain and key its certificates have there. */
    EIDQ_2021E("+37269930366", "51307149560", EndResult.OK, "EE", 0),
    EIDQ_2021E_LT("+37069930366", "60706225732", EndResult.OK, "LT", 0),
    EID_SK_2016("+37268000769", "60001017869", EndResult.OK, "EE", 1),
    ESTEID_SK_2015("+37200000766", "60001019906", EndResult.OK, "EE", 2),
    RSA_ONLY("+37200001566", "39901019992", EndResult.OK, "EE", 3),

    NOT_MID_CLIENT("+37200000266", "60001019939", EndResult.NOT_MID_CLIENT),
    DELIVERY_ERROR("+37207110066", "60001019947", EndResult.DELIVERY_ERROR),
    USER_CANCELLED("+37201100266", "60001019950", EndResult.USER_CANCELLED),
    SIGNATURE_HASH_MISMATCH("+37200000666", "60001019961", EndResult.SIGNATURE_HASH_MISMATCH),
    SIM_ERROR("+37201200266", "60001019972", EndResult.SIM_ERROR),
    PHONE_ABSENT("+37213100266", "60001019983", EndResult.PHONE_ABSENT),
    TIMEOUT("+37266000266", "50001018908", EndResult.TIMEOUT),

    /** The phone of one user with the identity number of another: a pair that is nobody. */
    MISMATCHED_PAIR(ESTEID_SK_2015.onDemo.phoneNumber, USER_CANCELLED.onDemo.nationalIdentityNumber,
            ESTEID_SK_2015.onMock.phoneNumber, USER_CANCELLED.onMock.nationalIdentityNumber)

    /** The pair a request carries: what the placeholders of a case stand for. */
    static class Identity {
        String phoneNumber
        String nationalIdentityNumber

        /** The country a certificate is issued for: Lithuanian numbers start with +370. */
        String getCountry() { phoneNumber.startsWith("+370") ? "LT" : "EE" }
    }

    /** SK's test number: what {@code demoSync} sends to DEMO. */
    final Identity onDemo
    /** The mock's own account: what the build sends to the mock. */
    final Identity onMock

    /** The {@code index}th account of the mock with this result in this country. */
    private Persona(String demoPhoneNumber, String demoNationalIdentityNumber, EndResult result, String country = "EE", int index = 0) {
        this.onDemo = new Identity(phoneNumber: demoPhoneNumber, nationalIdentityNumber: demoNationalIdentityNumber)
        def account = new TestAccounts().all().findAll {
            it.endResult() == result && it.phoneNumber().startsWith(country == "LT" ? "+370" : "+372")
        }[index]
        this.onMock = new Identity(phoneNumber: account.phoneNumber(), nationalIdentityNumber: account.nationalIdentityNumber())
    }

    private Persona(String demoPhoneNumber, String demoNationalIdentityNumber, String mockPhoneNumber, String mockNationalIdentityNumber) {
        this.onDemo = new Identity(phoneNumber: demoPhoneNumber, nationalIdentityNumber: demoNationalIdentityNumber)
        this.onMock = new Identity(phoneNumber: mockPhoneNumber, nationalIdentityNumber: mockNationalIdentityNumber)
    }
}
