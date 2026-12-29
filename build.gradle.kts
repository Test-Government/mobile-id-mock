import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.IsoFields

plugins {
    application
    groovy // Spock (Groovy) tests under src/test/groovy
    // One runnable jar (build/libs/mobile-id-mock-<version>-all.jar) for image builders that take a jar.
    id("com.gradleup.shadow") version "9.6.1"
}

group = "ee.testgov"
version = "0.1.0-SNAPSHOT"

java {
    toolchain {
        languageVersion = JavaLanguageVersion.of(25)
    }
}

repositories {
    mavenCentral()
}

dependencies {
    implementation("io.javalin:javalin:7.2.4")
    // The whole Jackson family through its BOM: the javalin-openapi plugin asks for Jackson 2.21.0, and the
    // higher version declared here wins for every Jackson module, so they stay on one patch and that
    // patch is one the image scan (scripts/image-scan.sh) has no finding with a fix for.
    implementation(platform("com.fasterxml.jackson:jackson-bom:2.21.10"))
    implementation("com.fasterxml.jackson.core:jackson-databind")
    implementation("org.slf4j:slf4j-simple:2.0.20")
    // GET /metrics: Micrometer's meters in the Prometheus text format (metrics/MockMetrics).
    implementation("io.micrometer:micrometer-registry-prometheus:1.18.1")

    // OpenAPI: spec generated at compile time from @OpenApi annotations, served + Swagger UI.
    implementation("io.javalin.community.openapi:javalin-openapi-plugin:7.2.4")
    implementation("io.javalin.community.openapi:javalin-swagger-plugin:7.2.4")
    annotationProcessor("io.javalin.community.openapi:openapi-annotation-processor:7.2.4")

    // Test framework: Spock (Groovy 6) + rest-assured, running on the JUnit Platform.
    testImplementation("org.apache.groovy:groovy:6.0.2")
    // groovy.json (JsonSlurper, JsonOutput), which the tests use themselves. rest-assured brought it until its 7.
    testImplementation("org.apache.groovy:groovy-json:6.0.2")
    testImplementation("org.spockframework:spock-core:2.5-groovy-6.0")
    testImplementation("io.rest-assured:rest-assured:7.0.1")
    // Apache's HTTP client, as rest-assured used until its 7. Its default since is the JDK's, which hands
    // every header name over in lower case: WireFormatSpec holds the mock to the names as they are on the wire.
    testImplementation("io.rest-assured:http-client-apache5:7.0.1")
    // The path engines behind jsonPath() and body("a.b", ...): since rest-assured 7 they are modules to ask for.
    // GPath is the syntax the tests are written in. No test reads XML, and Groovy still needs the XML one:
    // it looks at every method of a response, and one of them returns an XmlPath.
    testImplementation("io.rest-assured:json-path-gpath:7.0.1")
    testImplementation("io.rest-assured:xml-path-gpath:7.0.1")
    // rest-assured pulls commons-codec 1.11 (flagged WS-2019-0379); force a patched version (test scope only).
    testImplementation("commons-codec:commons-codec:1.17.1")
    testRuntimeOnly("org.junit.platform:junit-platform-launcher")
    // Test certificates are made, and certificate profiles read, with BouncyCastle; the mock itself signs with the JDK's providers.
    testImplementation("org.bouncycastle:bcpkix-jdk18on:1.84")

    // SK's official Mobile-ID client — acceptance harness verifying the mock against real RP code.
    // See README, "Compared with DEMO". It brings bcprov-jdk15on, which collides with the mock's jdk18on edition.
    testImplementation("ee.sk.mid:mid-rest-java-client:1.7") {
        exclude(group = "org.bouncycastle", module = "bcprov-jdk15on")
    }
}

application {
    mainClass = "ee.testgov.mobileidmock.Application"
}

tasks.withType<JavaCompile> {
    options.compilerArgs.addAll(listOf("-Xlint:all", "-Xlint:-processing"))
}

// The line GET /version answers: the form of DEMO's version line with the mock's own values
// (docs/adr/0015). The numbers are the ISO week the jar was built in, as year.week.day of the week,
// and the time is the minute of the build in Tallinn. SOURCE_DATE_EPOCH, where a builder sets it,
// is that time. Written once per build directory: a clean build, an image build included, has
// its own.
val mockVersion = tasks.register("mockVersion") {
    val directory = layout.buildDirectory.dir("generated/mock-version")
    outputs.dir(directory)
    doLast {
        val built = (System.getenv("SOURCE_DATE_EPOCH")?.toLongOrNull()?.let(Instant::ofEpochSecond)
            ?: Instant.now()).atZone(ZoneId.of("Europe/Tallinn"))
        directory.get().file("mock-version.txt").asFile.writeText(
            "Version: %d.%d.%d. Built: %s\n".format(
                built.get(IsoFields.WEEK_BASED_YEAR),
                built.get(IsoFields.WEEK_OF_WEEK_BASED_YEAR),
                built.dayOfWeek.value,
                built.format(DateTimeFormatter.ofPattern("dd.MM.yyyy HH:mm"))))
    }
}
sourceSets.main { resources.srcDir(mockVersion) }

tasks.test {
    useJUnitPlatform()
    // The probe of DEMO is no part of a build, whatever the environment or a system property says:
    // only the demoSync task below runs it.
    filter { excludeTestsMatching("*DemoSyncSpec") }
    // JarStopSpec starts the jar the build made and stops it with a signal.
    dependsOn(tasks.shadowJar)
    inputs.files(tasks.shadowJar)
    systemProperty("mock.jar", tasks.shadowJar.get().archiveFile.get().asFile.path)
}

// The probe of SK's DEMO service: the only task that leaves the machine, never part of a build.
//   ./gradlew demoSync                 compare DEMO's answers to the core cases with the fixtures (about 20 requests)
//   ./gradlew demoSync -Pscope=full    the same for every case
//   ./gradlew demoSync -Pmode=harvest  send every case and rewrite the fixtures (raw answers, reduced to placeholders) and demo-version.txt
//   ... -Pcase=<name>                  that one case only (and the version)
// On a CI machine (CI or GITHUB_ACTIONS set) the probe refuses unless scripts/demo-drift.sh started it
// (demo/DemoGuard): a build job or a pull request's job that names this task calls nothing.
tasks.register<Test>("demoSync") {
    description = "Compares SK's Mobile-ID DEMO with the fixtures (or harvests them with -Pmode=harvest)."
    group = "verification"
    testClassesDirs = sourceSets.test.get().output.classesDirs
    classpath = sourceSets.test.get().runtimeClasspath
    useJUnitPlatform()
    filter { includeTestsMatching("*DemoSyncSpec") }
    systemProperty("demo.mode", providers.gradleProperty("mode").getOrElse("check"))
    systemProperty("demo.scope", providers.gradleProperty("scope").getOrElse("core"))
    providers.gradleProperty("case").orNull?.let { systemProperty("demo.case", it) }
    outputs.upToDateWhen { false }
    testLogging { showStandardStreams = true }
}

tasks.shadowJar {
    // INCLUDE lets the transformer see every copy of a service file; the default drops all but the first.
    duplicatesStrategy = DuplicatesStrategy.INCLUDE
    mergeServiceFiles()
}

// fetchRefs (reading copies of SK's documentation under refs/) is in its own script: it is no part of the build.
apply(from = "gradle/refs.gradle.kts")
