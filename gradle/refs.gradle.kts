// fetchRefs: reading copies of SK's public Mobile-ID material under refs/, as refs/SOURCES.tsv pins them.
// refs/README.md says what the directory is. The task needs the network and is no part of build, check or ci.
//   ./gradlew fetchRefs            every row of the manifest
//   ./gradlew fetchRefs -Pid=<id>  that row only
//
// refsUnpackTest is part of `check`: it needs no network. It holds RefsArchive, below, to its refusals
// with archives it makes itself.

import java.io.DataInputStream
import java.io.EOFException
import java.io.InputStream
import java.net.URI
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.nio.file.Files
import java.security.MessageDigest
import java.time.Duration
import java.util.HexFormat
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream
import javax.inject.Inject

/**
 * What may be written under refs/, and how an archive gets there. Nothing is left to the unpacking
 * library: every entry's own path and every link's target is looked at here, before a byte is written.
 */
object RefsArchive {

    /** The two committed files of refs/: a row with such an id would replace one by a directory. */
    private val committed = setOf("README.md", "SOURCES.tsv")

    fun checkId(id: String) {
        require(Regex("[A-Za-z0-9._-]+").matches(id) && id != "." && id != "..") { "refs/SOURCES.tsv: not a directory name: $id" }
        require(committed.none { it.equals(id, ignoreCase = true) }) { "refs/SOURCES.tsv: the id $id is a committed file of refs/, not a directory for fetched material" }
    }

    /** The segments of a path inside the archive; refuses a path that is absolute or steps upwards. */
    private fun segments(path: String, what: String): List<String> {
        require(!path.startsWith("/") && !path.contains('\\') && !Regex("^[A-Za-z]:.*").matches(path)) { "$what is an absolute path, or has a backslash: $path" }
        val segments = path.split('/').filter { it.isNotEmpty() && it != "." }
        require(".." !in segments) { "$what steps out of its directory: $path" }
        return segments
    }

    /** Where a link of the entry at {@code from} points, as segments from the archive's root; refuses one that leaves the archive's one directory. */
    private fun linkTarget(entry: TarEntry, from: List<String>): List<String> {
        val link = entry.linkName
        require(!link.startsWith("/") && !link.contains('\\') && !Regex("^[A-Za-z]:.*").matches(link)) { "the link ${entry.name} points to an absolute path: $link" }
        // A symbolic link is read from the directory it is in, a hard link from the archive's root.
        val resolved = (if (entry.isSymbolicLink) from.dropLast(1) else emptyList()).toMutableList()
        for (segment in link.split('/')) {
            when (segment) {
                "", "." -> {}
                ".." -> {
                    require(resolved.isNotEmpty()) { "the link ${entry.name} leaves the archive: $link" }
                    resolved.removeLast()
                }
                else -> resolved += segment
            }
        }
        require(resolved.isNotEmpty() && resolved.first() == from.first()) { "the link ${entry.name} leaves the archive's directory: $link" }
        return resolved
    }

    /** One entry of a tar file, as far as unpacking looks at it. */
    class TarEntry(val name: String, val type: Char, val linkName: String, val size: Long) {
        val isFile get() = type == '0' || type == '\u0000'
        val isDirectory get() = type == '5'
        val isLink get() = type == '1'
        val isSymbolicLink get() = type == '2'
    }

    private fun text(header: ByteArray, from: Int, length: Int): String {
        val end = (from until from + length).firstOrNull { header[it] == 0.toByte() } ?: (from + length)
        return String(header, from, end - from, Charsets.UTF_8)
    }

    private fun octal(header: ByteArray, from: Int, length: Int, what: String): Long =
        requireNotNull(text(header, from, length).trim().ifEmpty { "0" }.toLongOrNull(8)) { "a tar header whose $what is no octal number" }

    /** The records of a pax header: "<length> <key>=<value>\n", of which the path and the link's target are read. */
    private fun pax(data: ByteArray): Map<String, String> {
        val records = mutableMapOf<String, String>()
        var at = 0
        while (at < data.size) {
            val space = (at until data.size).firstOrNull { data[it] == ' '.code.toByte() } ?: break
            val length = requireNotNull(String(data, at, space - at, Charsets.US_ASCII).toIntOrNull()) { "a pax header that cannot be read" }
            require(length > space - at + 1 && at + length <= data.size) { "a pax header that cannot be read" }
            val record = String(data, space + 1, at + length - space - 2, Charsets.UTF_8)
            records[record.substringBefore('=')] = record.substringAfter('=')
            at += length
        }
        return records
    }

    /**
     * Reads a .tar.gz entry by entry: plain tar headers (with the ustar prefix), pax headers and
     * GNU long names, which is what GitHub's archives and tar itself write. The global pax header
     * is passed over. An entry of any other type than file, directory or link is handed on as it
     * is, for the caller to refuse.
     */
    private fun entries(archive: File, visit: (TarEntry, InputStream) -> Unit) {
        DataInputStream(GZIPInputStream(archive.inputStream().buffered())).use { tar ->
            var longName: String? = null
            var longLink: String? = null
            val header = ByteArray(512)
            while (true) {
                try {
                    tar.readFully(header)
                } catch (e: EOFException) {
                    break
                }
                if (header.all { it == 0.toByte() }) {
                    break
                }
                val sum = header.indices.sumOf { if (it in 148..155) 32 else header[it].toInt() and 0xff }
                require(octal(header, 148, 8, "checksum") == sum.toLong()) { "a tar header with a wrong checksum" }
                val size = octal(header, 124, 12, "size")
                require(size in 0..(1L shl 31)) { "a tar entry of $size bytes" }
                val type = Char(header[156].toInt() and 0xff)
                val padding = (512 - size % 512) % 512
                if (type == 'g' || type == 'x' || type == 'L' || type == 'K') {
                    val data = ByteArray(size.toInt())
                    tar.readFully(data)
                    tar.skipNBytes(padding)
                    when (type) {
                        'x' -> pax(data).let { longName = it["path"] ?: longName; longLink = it["linkpath"] ?: longLink }
                        'L' -> longName = text(data, 0, data.size)
                        'K' -> longLink = text(data, 0, data.size)
                    }
                    continue
                }
                val prefix = if (text(header, 257, 5) == "ustar") text(header, 345, 155) else ""
                val name = longName ?: (if (prefix.isEmpty()) "" else "$prefix/") + text(header, 0, 100)
                val entry = TarEntry(name, type, longLink ?: text(header, 157, 100), size)
                longName = null
                longLink = null
                val content = tar.readNBytes(if (entry.isFile) size.toInt() else 0)
                require(!entry.isFile || content.size.toLong() == size) { "the archive ends inside ${entry.name}" }
                if (entry.isFile) {
                    tar.skipNBytes(padding)
                }
                visit(entry, content.inputStream())
            }
        }
    }

    /**
     * Unpacks a .tar.gz that holds one directory into {@code target}, without that directory in the
     * paths. The whole archive is read once first: an entry with an absolute path or a `..`, a link
     * that points out of the archive's directory, or anything that is neither a file, a directory
     * nor a link refuses the archive, and then nothing is written and {@code target} is left as it
     * was. Links that stay inside are not created: the copy is for reading, and no later entry can
     * then be written through one. Returns how many files were written.
     */
    fun unpack(archive: File, target: File): Int {
        var top: String? = null
        entries(archive) { entry, _ ->
            val path = segments(entry.name, "the entry")
            require(path.isNotEmpty()) { "an entry without a path: ${entry.name}" }
            require(top == null || top == path.first()) { "the archive holds more than one directory: $top and ${path.first()}" }
            top = path.first()
            when {
                entry.isSymbolicLink || entry.isLink -> linkTarget(entry, path)
                entry.isDirectory || entry.isFile -> {}
                else -> throw IllegalArgumentException("the entry ${entry.name} is neither a file, a directory nor a link")
            }
        }
        requireNotNull(top) { "the archive is empty" }

        val root = target.toPath().toAbsolutePath().normalize()
        target.deleteRecursively()
        Files.createDirectories(root)
        var written = 0
        entries(archive) { entry, content ->
            if (entry.isSymbolicLink || entry.isLink) {
                return@entries
            }
            val path = segments(entry.name, "the entry").drop(1)
            if (path.isEmpty()) {
                return@entries
            }
            val destination = root.resolve(path.joinToString("/")).normalize()
            check(destination.startsWith(root)) { "the entry ${entry.name} would be written outside $root" }
            if (entry.isDirectory) {
                Files.createDirectories(destination)
            } else {
                Files.createDirectories(destination.parent)
                Files.copy(content, destination)
                written++
            }
        }
        return written
    }
}

abstract class FetchRefs : DefaultTask() {

    @get:InputFile
    abstract val manifest: RegularFileProperty

    @get:Internal
    abstract val refsDir: DirectoryProperty

    @get:Internal
    abstract val downloadDir: DirectoryProperty

    @get:Input
    @get:Optional
    abstract val only: Property<String>

    @get:Inject
    abstract val files: FileSystemOperations

    @TaskAction
    fun fetch() {
        val rows = manifest.get().asFile.readLines()
            .filter { it.isNotBlank() && !it.startsWith("#") }
            .drop(1) // the header
            .map { it.split('\t') }
        rows.forEach { require(it.size == 7) { "refs/SOURCES.tsv: a row needs 7 tab-separated columns: ${it.joinToString(" | ")}" } }
        val selected = rows.filter { !only.isPresent || it[0] == only.get() }
        require(selected.isNotEmpty()) { "refs/SOURCES.tsv has no row with the id ${only.orNull}" }

        val http = HttpClient.newBuilder()
            .followRedirects(HttpClient.Redirect.NORMAL)
            .connectTimeout(Duration.ofSeconds(20))
            .build()
        val failures = mutableListOf<String>()
        for ((id, kind, url, ref, sha256) in selected) {
            RefsArchive.checkId(id)
            require(kind == "github-archive" || kind == "file") { "refs/SOURCES.tsv: $id has the unknown kind $kind" }

            val download = downloadDir.get().asFile.also { it.mkdirs() }.resolve(id)
            val request = HttpRequest.newBuilder(URI.create(url))
                .timeout(Duration.ofMinutes(2))
                .header("User-Agent", "fetchRefs")
                .GET().build()
            val response = http.send(request, HttpResponse.BodyHandlers.ofFile(download.toPath()))
            if (response.statusCode() != 200) {
                failures += "$id: HTTP ${response.statusCode()} from $url"
                continue
            }
            val actual = HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(Files.readAllBytes(download.toPath())))
            if (actual != sha256) {
                failures += "$id: sha256 is $actual, the manifest says $sha256 (ref $ref). Nothing was unpacked."
                continue
            }

            // Verified: only now does anything reach refs/.
            val target = refsDir.get().dir(id)
            if (kind == "github-archive") {
                try {
                    val written = RefsArchive.unpack(download, target.asFile)
                    logger.lifecycle("$id: the commit $ref, sha256 as pinned, $written files in refs/$id")
                } catch (e: IllegalArgumentException) {
                    failures += "$id: the archive is refused, nothing was unpacked: ${e.message}"
                }
            } else {
                files.delete { delete(target) }
                files.copy {
                    into(target)
                    from(download)
                    rename { url.substringAfterLast('/') }
                }
                // The address has no revision in it: what arrived is the page as it is today, and
                // the checksum alone says that it is the text that was pinned.
                logger.lifecycle("$id: the current text, sha256 as pinned (the wiki's head was $ref then), in refs/$id")
            }
        }
        if (failures.isNotEmpty()) {
            throw GradleException(failures.joinToString("\n"))
        }
    }
}

tasks.register<FetchRefs>("fetchRefs") {
    description = "Downloads SK's public Mobile-ID material as refs/SOURCES.tsv pins it, verifies each sha256 and unpacks under refs/."
    group = "documentation"
    manifest = layout.projectDirectory.file("refs/SOURCES.tsv")
    refsDir = layout.projectDirectory.dir("refs")
    downloadDir = layout.buildDirectory.dir("tmp/fetchRefs")
    only = providers.gradleProperty("id")
    outputs.upToDateWhen { false }
}

/** The refusals of RefsArchive, against archives made here. No network, nothing outside build/. */
abstract class RefsUnpackTest : DefaultTask() {

    @get:OutputDirectory
    abstract val workDir: DirectoryProperty

    /** One entry of a made-up archive: a path, and either content, a directory, or a link's target. */
    class Entry(val path: String, val content: String? = null, val symlink: String? = null, val hardlink: String? = null, val device: Boolean = false)

    /** A tar header as tar writes it: the name, the type, the size, the link's target, and their checksum. */
    private fun header(path: String, type: Char, size: Int, link: String): ByteArray {
        val header = ByteArray(512)
        fun put(text: String, at: Int) = text.toByteArray().copyInto(header, at)
        put(path, 0)
        put("0000644\u0000", 100)
        put(String.format("%011o\u0000", size), 124)
        put("        ", 148)
        header[156] = type.code.toByte()
        put(link, 157)
        put("ustar\u000000", 257)
        put(String.format("%06o\u0000 ", header.sumOf { it.toInt() and 0xff }), 148)
        return header
    }

    private fun archive(name: String, vararg entries: Entry): File {
        val file = workDir.get().asFile.resolve("$name.tar.gz")
        GZIPOutputStream(file.outputStream()).use { tar ->
            for (entry in entries) {
                val bytes = (entry.content ?: "").toByteArray()
                when {
                    entry.symlink != null -> tar.write(header(entry.path, '2', 0, entry.symlink))
                    entry.hardlink != null -> tar.write(header(entry.path, '1', 0, entry.hardlink))
                    entry.device -> tar.write(header(entry.path, '3', 0, ""))
                    entry.path.endsWith("/") -> tar.write(header(entry.path, '5', 0, ""))
                    else -> {
                        tar.write(header(entry.path, '0', bytes.size, ""))
                        tar.write(bytes)
                        tar.write(ByteArray((512 - bytes.size % 512) % 512))
                    }
                }
            }
            tar.write(ByteArray(1024))
        }
        return file
    }

    @TaskAction
    fun test() {
        val work = workDir.get().asFile
        work.deleteRecursively()
        work.mkdirs()
        val failures = mutableListOf<String>()

        listOf("README.md", "SOURCES.tsv", "readme.md", "..", ".", "a/b", "").forEach { id ->
            if (runCatching { RefsArchive.checkId(id) }.isSuccess) {
                failures += "the id '$id' was accepted"
            }
        }
        if (runCatching { RefsArchive.checkId("SK-EID_MID.wiki-environment") }.isFailure) {
            failures += "the id of a row of the manifest was refused"
        }

        val target = work.resolve("target")
        val good = archive("good",
            Entry("repo-1/"), Entry("repo-1/a.txt", "a"), Entry("repo-1/docs/b.txt", "b"),
            Entry("repo-1/docs/inside", symlink = "../a.txt"), Entry("repo-1/hard", hardlink = "repo-1/a.txt"))
        val written = runCatching { RefsArchive.unpack(good, target) }
        val files = target.walkTopDown().filter { it.isFile }.map { it.relativeTo(target).invariantSeparatorsPath }.toSortedSet()
        if (written.getOrNull() != 2 || files != sortedSetOf("a.txt", "docs/b.txt")) {
            failures += "a sound archive: wrote ${written.getOrNull()} files, $files (${written.exceptionOrNull()})"
        }

        mapOf(
            "a path with .." to arrayOf(Entry("repo-1/a.txt", "a"), Entry("repo-1/../../escaped.txt", "x")),
            "a path that ends in .." to arrayOf(Entry("repo-1/a.txt", "a"), Entry("repo-1/docs/..", "x")),
            "an absolute path" to arrayOf(Entry("repo-1/a.txt", "a"), Entry("/escaped.txt", "x")),
            "a path with a backslash" to arrayOf(Entry("repo-1/a.txt", "a"), Entry("repo-1\\..\\escaped.txt", "x")),
            "a second directory" to arrayOf(Entry("repo-1/a.txt", "a"), Entry("other/escaped.txt", "x")),
            "a symbolic link out of the archive" to arrayOf(Entry("repo-1/a.txt", "a"), Entry("repo-1/docs/out", symlink = "../../escaped.txt")),
            "a symbolic link into a sibling" to arrayOf(Entry("repo-1/a.txt", "a"), Entry("repo-1/out", symlink = "../other/escaped.txt")),
            "a symbolic link to an absolute path" to arrayOf(Entry("repo-1/a.txt", "a"), Entry("repo-1/out", symlink = "/etc/hostname")),
            "a hard link out of the archive" to arrayOf(Entry("repo-1/a.txt", "a"), Entry("repo-1/out", hardlink = "../escaped.txt")),
            "a device" to arrayOf(Entry("repo-1/a.txt", "a"), Entry("repo-1/null", device = true)),
            "a hard link to an absolute path" to arrayOf(Entry("repo-1/a.txt", "a"), Entry("repo-1/out", hardlink = "/etc/hostname")),
        ).entries.forEachIndexed { index, (what, entries) ->
            val bad = archive("bad-$index", *entries)
            val result = runCatching { RefsArchive.unpack(bad, target) }
            if (result.exceptionOrNull() !is IllegalArgumentException) {
                failures += "$what: not refused (${result.exceptionOrNull() ?: "unpacked"})"
            }
            // A refused archive leaves what was there, and nothing beside it.
            val left = target.walkTopDown().filter { it.isFile }.map { it.relativeTo(target).invariantSeparatorsPath }.toSortedSet()
            if (left != sortedSetOf("a.txt", "docs/b.txt")) {
                failures += "$what: the target was touched: $left"
            }
            if (work.walkTopDown().any { it.name == "escaped.txt" } || work.parentFile.resolve("escaped.txt").exists()) {
                failures += "$what: a file was written outside the target"
            }
        }

        if (failures.isNotEmpty()) {
            throw GradleException("refsUnpackTest:\n" + failures.joinToString("\n"))
        }
        logger.lifecycle("refsUnpackTest: the ids and the archives that must be refused are refused")
    }
}

val refsUnpackTest = tasks.register<RefsUnpackTest>("refsUnpackTest") {
    description = "Holds the unpacking of fetchRefs to its refusals, with archives made on the spot. No network."
    group = "verification"
    workDir = layout.buildDirectory.dir("tmp/refsUnpackTest")
    outputs.upToDateWhen { false }
}
tasks.named("check") { dependsOn(refsUnpackTest) }
