package com.adnogpu.newclass.update

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.security.MessageDigest

internal data class UpdatePackage(
    val code: Long, val name: String, val size: Long, val sha: String, val url: String,
) {
    init {
        require(code in 1..Int.MAX_VALUE && name.isNotBlank() && name.length <= 100)
        require(size in 4..1073741824L && sha.matches(Regex("[0-9a-f]{64}")))
        require(isAllowedDownloadUrl(url))
    }

    val key get() = "$code-$size-$sha"

    companion object {
        const val SOURCE_HOST = "github.com"
        private val DOWNLOAD_PATH = Regex(
            "^/([A-Za-z0-9][A-Za-z0-9-]{0,38})/([A-Za-z0-9][A-Za-z0-9._-]{0,99})/releases/latest/download/newclass\\.apk$",
        )

        /** Resolve the latest published release; version tags and their older assets stay intact. */
        fun isAllowedDownloadUrl(value: String): Boolean {
            if (value.any { it.code <= 32 || it.code >= 127 }) return false
            val uri = try { URI(value) } catch (_: Exception) { return false }
            if (uri.scheme != "https" || uri.isOpaque || uri.rawUserInfo != null ||
                uri.rawQuery != null || uri.rawFragment != null) return false
            if (!uri.host.equals(SOURCE_HOST, ignoreCase = true)) return false
            if (uri.port != -1 && uri.port != 443) return false
            val groups = DOWNLOAD_PATH.matchEntire(uri.rawPath)?.groupValues ?: return false
            return !groups[2].contains("..")
        }
    }
}

internal data class ApkIdentity(val id: String, val code: Long, val name: String?, val signers: Set<String>)

internal enum class ArchiveError(val message: String) {
    PATH("更新缓存路径异常，请清理更新缓存后重试"),
    SIZE("安装包缺失或大小不符，请重新下载"),
    DIGEST("安装包内容校验失败，请重新下载"),
    PARSE("系统无法解析安装包，请重新下载或检查更新源"),
    PACKAGE("安装包的应用包名不匹配，已停止安装"),
    VERSION("安装包版本与更新信息不符，请重新检查更新"),
    NOT_NEWER("已安装相同或更高版本，无需更新"),
    SIGNERS_UNAVAILABLE("系统无法读取应用签名，已停止更新，请检查更新源"),
    SIGNERS_DIFFER("安装包与当前应用的签名不同，已停止安装。请核对来源，勿卸载原应用"),
}

internal fun UpdatePackage.identityError(current: ApkIdentity, candidate: ApkIdentity?): ArchiveError? = when {
    candidate == null -> ArchiveError.PARSE
    current.id != candidate.id -> ArchiveError.PACKAGE
    // A version error must not conceal a confirmed signer conflict from the fallback UI.
    current.signers.isNotEmpty() && candidate.signers.isNotEmpty() &&
        current.signers != candidate.signers -> ArchiveError.SIGNERS_DIFFER
    candidate.code != code || candidate.name != name -> ArchiveError.VERSION
    code <= current.code -> ArchiveError.NOT_NEWER
    current.signers.isEmpty() || candidate.signers.isEmpty() -> ArchiveError.SIGNERS_UNAVAILABLE
    else -> null
}

internal fun UpdatePackage.fileError(directory: File, file: File): ArchiveError? {
    // A device can alias the app cache. Resolve the parent, never the expected leaf.
    val expected = File(directory.canonicalFile, "$key.apk")
    return when {
        file.name != expected.name || file.canonicalFile != expected -> ArchiveError.PATH
        !file.isFile || file.length() != size -> ArchiveError.SIZE
        else -> null
    }
}

internal fun UpdatePackage.matches(file: File, check: () -> Unit = {}): Boolean {
    if (!file.isFile || file.length() != size) return false
    val digest = MessageDigest.getInstance("SHA-256")
    file.inputStream().use { input ->
        val buffer = ByteArray(65536)
        while (true) {
            check()
            val length = input.read(buffer)
            if (length < 0) break
            digest.update(buffer, 0, length)
        }
    }
    return digest.digest().joinToString("") { "%02x".format(it) } == sha
}

/** Files are private to one (versionCode, length, SHA-256) tuple. A strong
 * validator also protects resumes against a replacement at the mutable latest URL. */
internal class UpdateTransfer(
    private val spec: UpdatePackage,
    directory: File,
    private val check: () -> Unit,
    private val progress: (String, Long, Boolean) -> Unit,
    private val connect: (URL) -> HttpURLConnection = { it.openConnection() as HttpURLConnection },
) {
    private val part = File(directory, "${spec.key}.part")
    private val validator = File(directory, "${spec.key}.etag")
    val apk = File(directory, "${spec.key}.apk")
    @Volatile private var connection: HttpURLConnection? = null

    fun stop() = connection?.disconnect()

    private fun reset() {
        if (part.exists() && !part.delete()) throw IOException("无法重置下载")
        validator.delete()
    }

    fun download(): File {
        if (apk.exists()) {
            if (spec.matches(apk, check)) return apk
            apk.delete()
        }
        val host = UpdatePackage.SOURCE_HOST
        check()
        try {
            if (part.length() > spec.size) reset()
            if (part.length() == spec.size && finish(host)) return apk
            progress(host, part.length(), false)
            // One fresh GET after an unsatisfiable or stale range; signed CDN redirects
            // are followed inside request() without restarting the transfer.
            if (!request()) {
                if (part.length() == spec.size && finish(host)) return apk
                reset()
                if (!request()) throw IOException("分段范围无效")
            }
            if (part.length() != spec.size) throw IOException("下载中断，已保留进度")
            if (!finish(host)) throw IOException("安装包校验失败")
            return apk
        } catch (error: IOException) {
            check()
            throw error
        }
    }

    private fun finish(host: String): Boolean {
        progress(host, spec.size, true)
        if (!spec.matches(part, check)) {
            reset()
            return false
        }
        check()
        if (!part.renameTo(apk)) throw IOException("无法保存安装包")
        validator.delete()
        return true
    }

    private fun request(): Boolean {
        var target = URL(spec.url)
        var redirects = 0
        while (true) {
            check()
            val offset = part.length()
            val oldTag = validator.takeIf { it.isFile }?.readText()?.takeIf { strongTag(it) }
            val http = connect(target)
            connection = http
            try {
                http.instanceFollowRedirects = false
                http.useCaches = false
                http.connectTimeout = 12000
                http.readTimeout = 20000
                http.setRequestProperty("Accept-Encoding", "identity")
                if (offset > 0) {
                    http.setRequestProperty("Range", "bytes=$offset-")
                    if (oldTag != null) http.setRequestProperty("If-Range", oldTag)
                }
                check()
                val status = http.responseCode
                if (status in REDIRECT_CODES) {
                    if (++redirects > MAX_REDIRECTS) throw IOException("更新重定向次数过多")
                    val location = http.getHeaderField("Location")?.trim().orEmpty()
                    if (location.isEmpty()) throw IOException("更新重定向缺少地址")
                    val next = try {
                        URI(target.toString()).resolve(location).toURL()
                    } catch (_: Exception) {
                        throw IOException("更新重定向地址无效")
                    }
                    if (!redirectAllowed(next)) throw IOException("更新重定向到不受信任的地址")
                    target = next
                    continue
                }
                if (status == 416) return false
                if (status != 200 && status != 206) throw IOException("更新服务器响应异常")
                val type = http.contentType?.substringBefore(';')?.trim()?.lowercase()
                if (type?.startsWith("text/") == true || type?.contains("json") == true ||
                    type?.contains("xml") == true || !http.contentEncoding.orEmpty().lowercase().let { it == "" || it == "identity" }) {
                    throw IOException("无效的安装包响应")
                }
                val tag = http.getHeaderField("ETag")?.takeIf { strongTag(it) }
                val start = if (status == 206) offset else 0L
                val range = http.getHeaderField("Content-Range")
                val length = if (status == 206) {
                    val fields = range?.let { RANGE.matchEntire(it)?.groupValues }
                    val end = fields?.get(2)?.toLongOrNull()
                    if (fields == null || fields[1].toLongOrNull() != start || end == null ||
                        end !in start until spec.size || fields[3].toLongOrNull() != spec.size) {
                        throw IOException("服务器返回的分段与版本不匹配")
                    }
                    if (start > 0 && oldTag != null && oldTag != tag) return false
                    end - start + 1
                } else {
                    if (range != null) throw IOException("完整响应含分段信息")
                    spec.size
                }
                if (http.contentLengthLong >= 0 && http.contentLengthLong != length) throw IOException("响应长度异常")
                http.inputStream.buffered().use { input ->
                    if (start == 0L) {
                        input.mark(4)
                        if (!MAGIC.all { input.read() == it }) throw IOException("安装包格式异常")
                        input.reset()
                        check()
                        reset()
                        if (tag != null) validator.writeText(tag)
                    }
                    copy(input, target.host, start, length)
                }
                return true
            } finally {
                http.disconnect()
                connection = null
            }
        }
    }

    private fun redirectAllowed(url: URL): Boolean {
        val host = url.host.lowercase()
        return url.protocol == "https" && (host == UpdatePackage.SOURCE_HOST || host.endsWith(".githubusercontent.com")) &&
            (url.port == -1 || url.port == 443) && url.userInfo == null
    }

    private fun copy(input: InputStream, host: String, start: Long, length: Long) {
        var count = 0L
        part.outputStreamFor(start).use { output ->
            val buffer = ByteArray(65536)
            while (true) {
                check()
                val n = input.read(buffer)
                if (n < 0) break
                check()
                if (count + n > length) throw IOException("分段超出范围")
                output.write(buffer, 0, n)
                count += n
                progress(host, start + count, false)
            }
        }
        if (count != length) throw IOException("下载中断，已保留进度")
    }

    private fun File.outputStreamFor(offset: Long): java.io.FileOutputStream {
        if (length() != offset) throw IOException("本地分段已变化")
        return java.io.FileOutputStream(this, offset > 0)
    }

    companion object {
        private val MAGIC = intArrayOf(80, 75, 3, 4)
        private val RANGE = Regex("bytes ([0-9]+)-([0-9]+)/([0-9]+)", RegexOption.IGNORE_CASE)
        private val REDIRECT_CODES = setOf(301, 302, 303, 307, 308)
        internal const val MAX_REDIRECTS = 5
        private fun strongTag(tag: String) = tag.length in 2..256 && tag.first() == '"' && tag.last() == '"' &&
            tag.all { it.code in 33..126 }
    }
}
