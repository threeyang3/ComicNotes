package com.manjian.preview.android

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val worker = Executors.newSingleThreadExecutor()
    private val documents by lazy { AndroidDocuments(applicationContext) }
    private val credentials by lazy { AndroidCredentials(applicationContext) }
    private val images by lazy { AndroidImages(applicationContext) }
    private var fileChannel: MethodChannel? = null
    private var linkChannel: MethodChannel? = null
    private var transferChannel: MethodChannel? = null
    private var platformChannel: MethodChannel? = null
    private var shareChannel: MethodChannel? = null
    private var clipboardChannel: MethodChannel? = null
    private var localeChannel: MethodChannel? = null
    private var japanese = false
    private fun localized(zh: String, ja: String) = if (japanese) ja else zh
    private var updateChannel: MethodChannel? = null
    private var selection: ((Intent?) -> Unit)? = null
    private val pendingFiles = ArrayDeque<Map<String, Any>>()
    private var pendingLink: String? = null
    private var filesReady = false
    private var linksReady = false

    override fun onCreate(savedInstanceState: Bundle?) {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        val messenger = engine.dartExecutor.binaryMessenger
        localeChannel = MethodChannel(messenger, "comicnotes/locale").apply {
            setMethodCallHandler { call, reply ->
                if (call.method == "setLanguage") {
                    japanese = call.arguments == "ja"
                    reply.success(null)
                } else reply.notImplemented()
            }
        }
        updateChannel = MethodChannel(messenger, "comicnotes/update").apply {
            setMethodCallHandler(AndroidUpdateInstaller(this@MainActivity, worker))
        }
        fileChannel = MethodChannel(messenger, "comicnotes/file-access").apply {
            setMethodCallHandler(::handleFiles)
        }
        linkChannel = MethodChannel(messenger, "comicnotes/source-links").apply {
            setMethodCallHandler { call, reply ->
                when (call.method) {
                    "ready" -> {
                        linksReady = true
                        reply.success(pendingLink)
                        pendingLink = null
                    }
                    "pause" -> {
                        linksReady = false
                        reply.success(null)
                    }
                    else -> reply.notImplemented()
                }
            }
        }
        transferChannel = MethodChannel(messenger, "comicnotes/android-files").apply {
            setMethodCallHandler(::handleTransfers)
        }
        platformChannel = MethodChannel(messenger, "comicnotes/platform").apply {
            setMethodCallHandler(::handlePlatform)
        }
        shareChannel = MethodChannel(messenger, "comicnotes/reader-share").apply {
            setMethodCallHandler { call, reply ->
                if (call.method == "shareImage" || call.method == "exportPageImage") {
                    handleImage(call, reply)
                } else reply.notImplemented()
            }
        }
        clipboardChannel = MethodChannel(messenger, "comicnotes/image-clipboard").apply {
            setMethodCallHandler { call, reply ->
                if (call.method == "writeImage") handleImage(call, reply) else reply.notImplemented()
            }
        }
        receive(intent)
    }

    override fun cleanUpFlutterEngine(engine: FlutterEngine) {
        val channels = listOf(
            fileChannel, linkChannel, transferChannel, platformChannel, shareChannel, clipboardChannel, updateChannel, localeChannel,
        )
        for (channel in channels) {
            channel?.setMethodCallHandler(null)
        }
        fileChannel = null
        linkChannel = null
        transferChannel = null
        platformChannel = null
        shareChannel = null
        clipboardChannel = null
        localeChannel = null
        updateChannel = null
        filesReady = false
        linksReady = false
        super.cleanUpFlutterEngine(engine)
    }

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }

    private fun handleFiles(call: MethodCall, reply: MethodChannel.Result) {
        when (call.method) {
            "pickFiles", "pickComicToRead" -> choose(
                Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*" // CBZ/MOBI may be labeled application/octet-stream by the provider.
                    putExtra(Intent.EXTRA_ALLOW_MULTIPLE, call.method == "pickFiles")
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                },
                reply,
            ) { chosen ->
                background(reply) { documents.selectFiles(uris(chosen)) }
            }
            "pickArtwork" -> choose(
                Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "image/*"
                    putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/png", "image/jpeg", "image/webp"))
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                },
                reply,
            ) { chosen ->
                background(reply) { chosen?.data?.let(documents::readArtwork) }
            }
            "pickFolder" -> choose(treeIntent(write = false), reply) { chosen ->
                background(reply) { chosen?.data?.let(documents::selectTree) }
            }
            "listDirectory" -> {
                val path = call.arguments as? String
                if (!AndroidDocuments.isAlias(path)) reply.notImplemented()
                else background(reply) { documents.list(path!!) }
            }
            "copyFile" -> {
                val source = call.argument<String>("source")
                val target = call.argument<String>("target")
                if (!AndroidDocuments.isAlias(source)) reply.notImplemented()
                else background(reply) {
                    documents.copy(source!!, target ?: throw IOException("Missing target"))
                    null
                }
            }
            "documentIdentity" -> {
                val path = call.arguments as? String
                if (!AndroidDocuments.isAlias(path)) reply.notImplemented()
                else background(reply) { documents.documentIdentity(path!!) }
            }
            "readFile", "readMangaTagSidecar" -> {
                val path = call.argument<String>("path")
                val limit = call.argument<Int>("limit") ?: 0
                if (!AndroidDocuments.isAlias(path)) reply.notImplemented()
                else background(reply) {
                    documents.readBytes(path!!, limit, sidecar = call.method == "readMangaTagSidecar")
                }
            }
            "release" -> background(reply) {
                (call.arguments as? String)?.let(documents::release)
                null
            }
            "ready" -> worker.execute {
                // Native cold-start file discovery runs on this same queue.
                runOnUiThread {
                    filesReady = true
                    reply.success(pendingFiles.toList())
                    pendingFiles.clear()
                }
            }
            "pause" -> {
                filesReady = false
                reply.success(null)
            }
            else -> reply.notImplemented()
        }
    }

    private fun handleTransfers(call: MethodCall, reply: MethodChannel.Result) {
        when (call.method) {
            "exportDirectory" -> {
                val path = call.arguments as? String
                if (path == null) {
                    reply.error("invalid_path", null, null)
                    return
                }
                choose(treeIntent(write = true), reply) { selected ->
                    background(reply) {
                        val target = selected?.data ?: return@background false
                        documents.exportDirectory(path, target)
                        true
                    }
                }
            }
            "exportText" -> {
                val name = call.argument<String>("name")
                val text = call.argument<String>("text")
                if (name == null || !AndroidDocuments.validJsonFilename(name) ||
                    text == null || text.length > MAX_EXPORT_TEXT_BYTES
                ) {
                    reply.error("invalid_export", localized("无法导出这份 JSON。", "この JSON を書き出せません。"), null)
                    return
                }
                val bytes = text.toByteArray(Charsets.UTF_8)
                if (bytes.size > MAX_EXPORT_TEXT_BYTES) {
                    reply.error("invalid_export", localized("JSON 大小超过 4 MiB。", "JSON が 4 MiB を超えています。"), null)
                    return
                }
                choose(createDocumentIntent("application/json", name), reply) { selected ->
                    background(reply) {
                        val target = selected?.data ?: return@background null
                        documents.saveFile(bytes, target) ?: name
                    }
                }
            }
            "importBackup", "importNoteBackup" -> choose(treeIntent(write = false), reply) { selected ->
                background(reply) {
                    val tree = selected?.data ?: return@background null
                    documents.importBackup(tree, notesOnly = call.method == "importNoteBackup")
                }
            }
            "releaseImport" -> background(reply) {
                (call.arguments as? String)?.let(documents::releaseImport)
                null
            }
            else -> reply.notImplemented()
        }
    }

    private fun handlePlatform(call: MethodCall, reply: MethodChannel.Result) {
        when (call.method) {
            "read", "write", "delete" -> background(reply) {
                val key = call.argument<String>("key") ?: ""
                val value = call.argument<String>("value")
                credentials.perform(call.method, key, value)
            }
            "openSeriesWebLink", "openMetadataLink" -> {
                val uri = call.argument<String>("url")?.let(Uri::parse)
                if (uri == null || uri.scheme !in setOf("https", "http") ||
                    uri.host.isNullOrEmpty() || uri.userInfo != null
                ) {
                    reply.success(false)
                    return
                }
                try {
                    startActivity(Intent(Intent.ACTION_VIEW, uri))
                    reply.success(true)
                } catch (_: ActivityNotFoundException) {
                    reply.success(false)
                } catch (_: SecurityException) {
                    reply.success(false)
                }
            }
            else -> reply.notImplemented()
        }
    }

    private fun handleImage(call: MethodCall, reply: MethodChannel.Result) {
        val png = call.argument<ByteArray>("png")
        if (!AndroidImages.validPng(png)) {
            reply.error("invalid_image", localized("图片为空、格式不正确或超过大小限制。", "画像が空か、形式が正しくないか、サイズの上限を超えています。"), null)
            return
        }
        if (call.method == "exportPageImage") {
            val title = AndroidImages.pngName(call.argument<String>("filename"))
            choose(createDocumentIntent("image/png", title), reply) { chosen ->
                background(reply) {
                    val uri = chosen?.data ?: return@background false
                    documents.saveFile(png!!, uri)
                    true
                }
            }
            return
        }
        worker.execute {
            val uri = try {
                images.stagePng(png!!)
            } catch (_: Exception) {
                runOnUiThread { reply.error("share_failed", localized("无法准备图片，请检查剩余存储空间。", "画像を準備できませんでした。ストレージの空き容量を確認してください。"), null) }
                return@execute
            }
            runOnUiThread {
                try {
                    val clip = ClipData.newUri(contentResolver, localized("漫笺图片", "漫箋の画像"), uri)
                    if (call.method == "writeImage") {
                        val clipboard = getSystemService(ClipboardManager::class.java)
                            ?: throw IllegalStateException("Clipboard unavailable")
                        clipboard.setPrimaryClip(clip)
                    } else {
                        val share = Intent(Intent.ACTION_SEND).apply {
                            type = "image/png"
                            clipData = clip
                            putExtra(Intent.EXTRA_STREAM, uri)
                            call.argument<String>("text")?.let { putExtra(Intent.EXTRA_TEXT, it) }
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        startActivity(Intent.createChooser(share, null))
                    }
                    reply.success(null)
                } catch (_: RuntimeException) {
                    reply.error("share_failed", localized("系统暂时无法分享或复制图片。", "現在、画像を共有またはコピーできません。"), null)
                }
            }
        }
    }

    private fun treeIntent(write: Boolean) = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        if (write) addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
    }

    private fun createDocumentIntent(mimeType: String, title: String) =
        Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mimeType
            putExtra(Intent.EXTRA_TITLE, title)
            addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        }

    @Suppress("DEPRECATION")
    private fun choose(
        intent: Intent,
        reply: MethodChannel.Result,
        completed: (Intent?) -> Unit,
    ) {
        if (selection != null) {
            reply.error("picker_busy", null, null)
            return
        }
        selection = completed
        try {
            startActivityForResult(intent, DOCUMENT_PICKER)
        } catch (_: RuntimeException) {
            selection = null
            reply.error("picker_unavailable", null, null)
        }
    }

    @Deprecated("Required by FlutterActivity's activity result API")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != DOCUMENT_PICKER) return
        val callback = selection ?: return
        selection = null
        callback(if (resultCode == Activity.RESULT_OK) data else null)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receive(intent)
    }

    private fun receive(intent: Intent?) {
        if (intent?.action != Intent.ACTION_VIEW) return
        val uri = intent.data ?: return
        if (uri.scheme == "manjian" && uri.host == "note" && uri.toString().length <= 4096) {
            val raw = uri.toString()
            if (linksReady) linkChannel?.invokeMethod("open", raw) else pendingLink = raw
        } else if (uri.scheme == "content") {
            worker.execute {
                val entry = try {
                    documents.selectFiles(listOf(uri))
                } catch (_: Exception) {
                    null
                } ?: return@execute
                runOnUiThread {
                    if (filesReady) fileChannel?.invokeMethod("open", entry)
                    else pendingFiles.addLast(entry)
                }
            }
        }
    }

    private fun background(reply: MethodChannel.Result, action: () -> Any?) {
        worker.execute {
            try {
                val result = action()
                runOnUiThread { reply.success(result) }
            } catch (error: AndroidCredentialException) {
                runOnUiThread { reply.error(error.code, null, null) }
            } catch (_: AndroidArtworkTooLargeException) {
                runOnUiThread { reply.error("image_too_large", null, null) }
            } catch (_: Exception) {
                runOnUiThread { reply.error("file_access_failed", null, null) }
            }
        }
    }

    private fun uris(result: Intent?): List<Uri> {
        if (result == null) return emptyList()
        return buildList {
            result.data?.let(::add)
            result.clipData?.let { clip ->
                for (index in 0 until clip.itemCount) clip.getItemAt(index).uri?.let(::add)
            }
        }.distinct()
    }

    private companion object {
        const val DOCUMENT_PICKER = 4905
        const val MAX_EXPORT_TEXT_BYTES = 4 * 1024 * 1024
    }
}
