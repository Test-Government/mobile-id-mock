# --- build: on the builder's own platform. The jar is the same for every architecture, so it is
# built once and each architecture's runtime stage copies it.
FROM --platform=$BUILDPLATFORM eclipse-temurin:25.0.5.1_2-jdk@sha256:ce2ef9d2d67a68de5e196d4de9d743327c44a10b57fe02ec39f572c652cacfd3 AS build
WORKDIR /src
# The wrapper and the build files first, in a layer of their own: a change of sources alone does
# not download Gradle and its plugins again.
COPY --chmod=0755 gradlew ./
COPY settings.gradle.kts build.gradle.kts ./
COPY gradle ./gradle
RUN ./gradlew --no-daemon dependencies --configuration runtimeClasspath
COPY src/main ./src/main
# The tests are the gate's (devbox run ci), not the image build's.
RUN ./gradlew --no-daemon shadowJar \
    && cp build/libs/mobile-id-mock-*-all.jar /mobile-id-mock.jar

# --- runtime: a JRE and the jar. Nothing here needs a shell: the entry point is the JVM itself.
FROM eclipse-temurin:25.0.5.1_2-jre-alpine@sha256:69c2a26e9894016e274c880fa542956d005b3755f84db765145185e87405bd89
# The base image is pinned by digest and is rebuilt less often than Alpine publishes fixes: take
# the fixed packages of its Alpine release at build time. The image is built once per commit and
# passed on by digest, so what was scanned is what is published.
RUN apk upgrade --no-cache
COPY --from=build /mobile-id-mock.jar /app/mobile-id-mock.jar
# The heap follows the container's memory limit. Set the variable to size it differently.
ENV JAVA_TOOL_OPTIONS="-XX:MaxRAMPercentage=75.0"
# A numeric user, so that "not root" can be checked without looking into the image. The mock
# writes no file; the JVM wants a writable /tmp, which is also the working directory, so the root
# file system can be read-only.
USER 65532:65532
WORKDIR /tmp
EXPOSE 8080
# The JVM is process 1 and gets the stop signal itself: the mock then finishes its open requests
# (STOP_TIMEOUT_MS). It ends on an OutOfMemoryError and does not limp on. That flag is here and
# not in JAVA_TOOL_OPTIONS, so that setting the variable does not drop it.
ENTRYPOINT ["java", "-XX:+ExitOnOutOfMemoryError", "-jar", "/app/mobile-id-mock.jar"]
