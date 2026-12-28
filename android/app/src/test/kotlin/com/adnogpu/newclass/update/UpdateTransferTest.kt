package com.adnogpu.newclass.update

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.CancellationException

class UpdateTransferTest {
    @get:Rule val folder = TemporaryFolder()
    private val bytes = byteArrayOf(80, 75, 3, 4, 5, 6, 7, 8, 9, 10)
    private val sha = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
    private val sourceUrl = "https://github.com/example/newclass/releases/latest/download/newclass.apk"
    private val spec = UpdatePackage(30, "1.5.0", bytes.size.toLong(), sha, sourceUrl)
    private val part get() = File(folder.root, "${spec.key}.part")
    private val tag get() = File(folder.root, "${spec.key}.etag")
    private val requests = mutableListOf<Reply>()

    private class Reply(
        url: URL, val status: Int, val data: ByteArray, val range: String? = null,
        val length: Long = data.size.toLong(), val type: String = "application/octet-stream",
        val tag: String? = "\"first\"", val location: String? = null,
    ) : HttpURLConnection(url) {
        override fun connect() = Unit
        override fun disconnect() = Unit
        override fun usingProxy() = false
        override fun getResponseCode() = status
        override fun getInputStream() = data.inputStream()
        override fun getContentLengthLong() = length
        override fun getContentType() = type
        override fun getHeaderField(name: String) = when (name) {
            "Content-Range" -> range
            "ETag" -> tag
            "Location" -> location
            else -> null
        }
    }

    private fun transfer(
        pkg: UpdatePackage = spec, check: () -> Unit = {}, progress: (String, Long, Boolean) -> Unit = { _, _, _ -> },
        reply: (URL) -> Reply,
    ) = UpdateTransfer(pkg, folder.root, check, progress) { url ->
        assertEquals("https", url.protocol)
        if (requests.isEmpty()) assertEquals(spec.url, url.toString())
        assertTrue(url.host == "github.com" || url.host.endsWith(".githubusercontent.com"))
        reply(url).also { requests.add(it) }
    }

    @Test fun interruptedStreamResumesAfterRecreatingDownloader() {
        val first = transfer { Reply(it, 200, bytes.copyOf(6), length = 10) }
        assertThrows(IOException::class.java) { first.download() }
        assertEquals(6L, part.length())
        val resumed = transfer { Reply(it, 206, bytes.copyOfRange(6, 10), "bytes 6-9/10") }
        assertArrayEquals(bytes, resumed.download().readBytes())
        assertEquals("bytes=6-", requests.last().getRequestProperty("Range"))
        assertEquals("\"first\"", requests.last().getRequestProperty("If-Range"))
        assertFalse(part.exists())
        assertFalse(tag.exists())
    }

    @Test fun ignoredRangeRewritesInsteadOfAppending() {
        part.writeBytes(bytes.copyOf(5))
        assertArrayEquals(bytes, transfer { Reply(it, 200, bytes) }.download().readBytes())
        assertEquals("bytes=5-", requests.single().getRequestProperty("Range"))
    }

    @Test fun unsatisfiableRangeResetsOnceThenDownloadsFresh() {
        part.writeBytes(bytes.copyOf(5))
        val result = transfer { if (requests.isEmpty()) Reply(it, 416, byteArrayOf()) else Reply(it, 200, bytes) }
        assertArrayEquals(bytes, result.download().readBytes())
        assertEquals(2, requests.size)
        assertEquals(null, requests.last().getRequestProperty("Range"))
    }

    @Test fun repeated416StopsAndCompletePartIsVerifiedWithoutNetwork() {
        val task = transfer { Reply(it, 416, byteArrayOf()) }
        assertThrows(IOException::class.java) { task.download() }
        assertEquals(2, requests.size)
        part.writeBytes(bytes)
        assertArrayEquals(bytes, task.download().readBytes())
        assertEquals(2, requests.size)
    }

    @Test fun wrongOffsetTotalEndOrLengthNeverAppends() {
        val prefix = bytes.copyOf(5)
        part.writeBytes(prefix)
        for (range in listOf(null, "bytes 4-9/10", "bytes 5-10/10", "bytes 5-9/11", "bytes 5-8/10", "bytes 5-4/10", "bytes 5-9/*")) {
            val task = transfer { Reply(it, 206, bytes.copyOfRange(5, 10), range) }
            assertThrows(IOException::class.java) { task.download() }
            assertArrayEquals(prefix, part.readBytes())
        }
    }

    @Test fun staleValidatorForcesFullRestart() {
        part.writeBytes(bytes.copyOf(5))
        tag.writeText("\"old\"")
        val task = transfer {
            if (requests.isEmpty()) Reply(it, 206, bytes.copyOfRange(5, 10), "bytes 5-9/10") else Reply(it, 200, bytes)
        }
        assertArrayEquals(bytes, task.download().readBytes())
        assertEquals(2, requests.size)
        assertEquals(null, requests.last().getRequestProperty("Range"))
    }

    @Test fun rejectsErrorPagesIncorrectSizeAndIncompleteRedirectsWithoutDestroyingValidPrefix() {
        part.writeBytes(bytes.copyOf(5))
        for (make in listOf<(URL) -> Reply>(
            { Reply(it, 200, bytes, type = "text/html; charset=utf-8") },
            { Reply(it, 200, "<html>oops".toByteArray()) },
            { Reply(it, 200, bytes, length = 12) },
            { Reply(it, 302, bytes) },
            { Reply(it, 200, bytes, range = "bytes 0-9/10") },
        )) {
            assertThrows(IOException::class.java) { transfer(reply = make).download() }
            assertFalse(requests.last().instanceFollowRedirects)
            assertEquals(5L, part.length())
        }
    }

    @Test fun corruptPartOrCompletePackageNeverPromoted() {
        val wrong = bytes.clone().also { it[8] = 0 }
        val task = transfer { Reply(it, 200, wrong) }
        part.writeBytes(wrong)
        task.apk.writeBytes(wrong)
        assertThrows(IOException::class.java) { task.download() }
        assertFalse(part.exists())
        assertFalse(task.apk.exists())
    }

    @Test fun isolationUsesVersionSizeAndHashAndOnlyAcceptsGitHubReleaseUrls() {
        assertFalse(spec.key == spec.copy(code = 31).key)
        assertFalse(spec.key == spec.copy(size = 20).key)
        assertFalse(spec.key == spec.copy(sha = "b".repeat(64)).key)
        for (url in listOf(
            "v4.gh-proxy.org", "https://newclass.afsmc.cn/newclass.apk", "http://github.com/example/newclass/releases/latest/download/newclass.apk",
            "https://github.com/example/newclass/releases/latest/download/other.apk", "https://github.com/example/newclass/releases/latest/download/newclass.apk?mirror=1",
            "https://github.com/example/foo..bar/releases/latest/download/newclass.apk", "https://user@github.com/example/newclass/releases/latest/download/newclass.apk",
            "https://github.com.evil.test/example/newclass/releases/latest/download/newclass.apk", "https://github.com:444/example/newclass/releases/latest/download/newclass.apk",
            "https://github.com/example/newclass/releases/download/latest/newclass.apk",
        )) {
            assertThrows(IllegalArgumentException::class.java) { spec.copy(url = url) }
        }
        val release = "/example/newclass/releases/latest/download/newclass.apk"
        assertTrue(UpdatePackage.isAllowedDownloadUrl("https://github.com$release"))
        assertTrue(UpdatePackage.isAllowedDownloadUrl("https://github.com:443$release"))
    }

    @Test fun signedCdnRedirectResumesWithoutLosingPrefixOrValidator() {
        val cdn = "https://release-assets.githubusercontent.com/assets/newclass.apk?sp=r&sig=example"
        val first = transfer {
            if (it.host == "github.com") Reply(it, 302, byteArrayOf(), location = cdn)
            else Reply(it, 200, bytes.copyOf(5), length = 10)
        }
        assertThrows(IOException::class.java) { first.download() }
        assertEquals(5L, part.length())
        val resumed = transfer {
            if (it.host == "github.com") Reply(it, 302, byteArrayOf(), location = cdn)
            else Reply(it, 206, bytes.copyOfRange(5, 10), "bytes 5-9/10")
        }
        assertArrayEquals(bytes, resumed.download().readBytes())
        assertEquals(4, requests.size)
        assertEquals(cdn, requests.last().url.toString())
        assertEquals("bytes=5-", requests.last().getRequestProperty("Range"))
        assertEquals("\"first\"", requests.last().getRequestProperty("If-Range"))
    }

    @Test fun redirectedResponseWithWrongRangeKeepsValidPrefix() {
        val cdn = "https://release-assets.githubusercontent.com/assets/newclass.apk"
        part.writeBytes(bytes.copyOf(5))
        val task = transfer {
            if (it.host == "github.com") Reply(it, 302, byteArrayOf(), location = cdn)
            else Reply(it, 206, bytes.copyOfRange(5, 10), "bytes 4-9/10")
        }
        assertThrows(IOException::class.java) { task.download() }
        assertEquals(2, requests.size)
        assertArrayEquals(bytes.copyOf(5), part.readBytes())
    }

    @Test fun redirectsOutsideGitHubHttpsAreRejectedWithoutTouchingPrefix() {
        part.writeBytes(bytes.copyOf(5))
        for (location in listOf(
            "http://github.com/example/newclass/releases/latest/download/newclass.apk",
            "https://github.com.evil.test/newclass.apk", "https://evilgithubusercontent.com/newclass.apk",
            "https://github.com@evil.test/newclass.apk", "https://github.com:444/newclass.apk",
        )) {
            val before = requests.size
            val task = transfer { Reply(it, 302, byteArrayOf(), location = location) }
            assertThrows(IOException::class.java) { task.download() }
            assertEquals(before + 1, requests.size)
            assertArrayEquals(bytes.copyOf(5), part.readBytes())
        }
    }

    @Test fun redirectLoopIsBounded() {
        val task = transfer { Reply(it, 302, byteArrayOf(), location = spec.url) }
        assertThrows(IOException::class.java) { task.download() }
        assertEquals(UpdateTransfer.MAX_REDIRECTS + 1, requests.size)
        assertTrue(requests.all { it.url.toString() == spec.url })
    }

    @Test fun cancelledDownloadStopsWithoutFollowingAnotherRedirectAndCanResume() {
        var cancelled = false
        val task = transfer(spec, check = {
            if (cancelled) throw CancellationException()
        }, progress = { _, count, _ -> if (count > 0) cancelled = true }) {
            Reply(it, 200, bytes.copyOf(5), length = 10)
        }
        assertThrows(CancellationException::class.java) { task.download() }
        assertEquals(1, requests.size)
        assertEquals(5L, part.length())
        val resumed = transfer { Reply(it, 206, bytes.copyOfRange(5, 10), "bytes 5-9/10") }
        assertArrayEquals(bytes, resumed.download().readBytes())
    }

    @Test fun packageVersionAndEveryCurrentSignerMustMatch() {
        val current = ApkIdentity("com.adnogpu.newclass", 29, "1.4.0", setOf("a", "b"))
        val next = current.copy(code = 30, name = "1.5.0")
        assertEquals(null, spec.identityError(current, next))
        assertEquals(ArchiveError.NOT_NEWER, spec.identityError(next, next))
        assertEquals(ArchiveError.PACKAGE, spec.identityError(current, next.copy(id = "other")))
        assertEquals(ArchiveError.VERSION, spec.identityError(current, next.copy(code = 31)))
        assertEquals(ArchiveError.VERSION, spec.identityError(current, next.copy(name = "1.6.0")))
        assertEquals(ArchiveError.SIGNERS_DIFFER, spec.identityError(current, next.copy(signers = setOf("b"))))
        assertEquals(ArchiveError.SIGNERS_DIFFER, spec.identityError(current, next.copy(signers = setOf("a", "x"))))
        assertEquals(ArchiveError.SIGNERS_DIFFER,
            spec.identityError(current, next.copy(code = 31, signers = setOf("x"))))
        assertEquals(ArchiveError.SIGNERS_UNAVAILABLE,
            spec.identityError(current.copy(signers = emptySet()), next.copy(signers = emptySet())))
    }

    @Test fun unreadableArchivesAndMissingSignersNeverPassOrReportAConfirmedMismatch() {
        val current = ApkIdentity("com.adnogpu.newclass", 32, "1.6.0", setOf("release"))
        val update = spec.copy(code = 34, name = "1.6.1")
        val next = current.copy(code = update.code, name = update.name)
        assertEquals(null, update.identityError(current, next))
        assertEquals(ArchiveError.PARSE, update.identityError(current, null))
        assertEquals(ArchiveError.SIGNERS_UNAVAILABLE, update.identityError(current, next.copy(signers = emptySet())))
        assertEquals(ArchiveError.SIGNERS_UNAVAILABLE, update.identityError(current.copy(signers = emptySet()), next))
    }

    @Test fun cacheAliasesAreAllowedButOtherFilesAreRejected() {
        val dir = folder.newFolder("updates")
        val alias = File(folder.root, "updates/../updates")
        val file = File(alias, "${spec.key}.apk")
        assertEquals(ArchiveError.SIZE, spec.fileError(alias, file))
        file.writeBytes(bytes)
        assertEquals(null, spec.fileError(alias, file))
        assertEquals(null, spec.fileError(dir, file.canonicalFile))
        assertEquals(ArchiveError.PATH, spec.fileError(dir, File(folder.root, file.name)))
        assertEquals(ArchiveError.PATH, spec.fileError(dir, File(dir, "${spec.key}.part")))
        file.appendBytes(byteArrayOf(0))
        assertEquals(ArchiveError.SIZE, spec.fileError(dir, file))
    }
}
