package com.manjian.preview.android

import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.UUID

internal class AndroidArtworkTooLargeException : IOException()

/** SAF grants live for one operation. The library stores its validated private copy. */
internal class AndroidDocuments(context: Context) {
    private val resolver = context.contentResolver
    private val filesRoot = context.filesDir.canonicalFile
    private val cacheRoot = context.cacheDir.canonicalFile
    private val leases = mutableMapOf<String, MutableMap<String, Entry>>()
    private val restoreProjects = mutableMapOf<String, File>()

    private data class Entry(val uri: Uri, val name: String, val tree: Uri? = null, val directory: Boolean = false)

    fun selectFiles(uris: List<Uri>): Map<String, Any>? = selection(
        buildMap {
            for (uri in uris) {
                if (uri.scheme != "content") continue
                val entry = fileEntry(uri) ?: continue
                put("$ALIAS_ROOT/${digest(uri.toString())}/${entry.name}", entry)
            }
        },
    )

    fun selectTree(uri: Uri): Map<String, Any>? {
        val root = treeEntry(uri)
        return selection(mapOf("$ALIAS_ROOT/${digest(uri.toString())}/${root.name}" to root))
    }

    private fun selection(entries: Map<String, Entry>): Map<String, Any>? {
        if (entries.isEmpty()) return null
        val lease = UUID.randomUUID().toString()
        leases[lease] = entries.toMutableMap()
        return mapOf("paths" to entries.keys.toList(), "lease" to lease)
    }

    fun release(lease: String) {
        leases.remove(lease)
    }

    fun documentIdentity(path: String): String? {
        val (_, entry) = requireEntry(path)
        if (entry.directory) return null
        val uri = entry.uri
        val documentId = runCatching { DocumentsContract.getDocumentId(uri) }.getOrNull()
        val identity = if (documentId == null) "uri\u0000$uri"
            else "document\u0000${uri.authority}\u0000$documentId"
        return "android-saf-document:${digest(identity)}"
    }

    fun list(path: String): List<Map<String, Any>> {
        val (children, folder) = requireEntry(path)
        val unique = mutableSetOf<String>()
        val ancestors = generateSequence(path) { parent ->
            parent.substringBeforeLast('/').takeIf(::isAlias)
        }.mapNotNull { children[it]?.uri }.toSet()
        return readTree(folder).sortedBy { it.uri.toString() }.mapNotNull { entry ->
            if (entry.uri in ancestors) return@mapNotNull null
            val name = when {
                unique.add(entry.name) -> entry.name
                else -> {
                    val stem = entry.name.substringBeforeLast('.', entry.name)
                    val suffix = entry.name.removePrefix(stem)
                    val alternate = "$stem (${digest(entry.uri.toString())})$suffix"
                    if (!unique.add(alternate)) throw IOException("Duplicate provider entry")
                    alternate
                }
            }
            val child = "$path/$name"
            children[child] = entry
            mapOf("path" to child, "directory" to entry.directory)
        }
    }

    fun copy(alias: String, target: String) {
        val (_, source) = requireEntry(alias)
        if (source.directory) throw IOException("Expected a file")
        val file = File(target).canonicalFile
        if (!file.isUnder(filesRoot) && !file.isUnder(cacheRoot)) {
            throw IOException("Copy target must be app-owned")
        }
        if (!file.createNewFile()) throw IOException("Copy target already exists")
        try {
            copyTo(source.uri, file)
        } catch (error: Exception) {
            file.delete()
            throw error
        }
    }

    fun readBytes(path: String, limit: Int, sidecar: Boolean): ByteArray? {
        require(limit in 1..8 * 1024 * 1024)
        val (entries, original) = requireEntry(path)
        val item = if (sidecar) {
            val parent = path.substringBeforeLast('/')
            val name = "${original.name}.mangatag.json"
            entries["$parent/$name"] ?: return null
        } else original
        if (item.directory) throw IOException("Expected a file")
        return readBoundedBytes(item.uri, limit)
    }

    fun readArtwork(uri: Uri): ByteArray {
        if (uri.scheme != "content") throw IOException("Expected a document URI")
        resolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst() && !cursor.isNull(0) && cursor.getLong(0) > MAX_ARTWORK_BYTES) {
                throw AndroidArtworkTooLargeException()
            }
        }
        return readBoundedBytes(uri, MAX_ARTWORK_BYTES) ?: throw AndroidArtworkTooLargeException()
    }

    private fun readBoundedBytes(uri: Uri, limit: Int): ByteArray? {
        val stream = resolver.openInputStream(uri) ?: throw IOException("Cannot open document")
        return stream.use { input ->
            val bytes = ByteArrayOutputStream()
            val buffer = ByteArray(16 * 1024)
            var remaining = limit
            while (true) {
                val count = input.read(buffer, 0, minOf(remaining + 1, buffer.size))
                if (count < 0) break
                remaining -= count
                if (remaining < 0) return null
                bytes.write(buffer, 0, count)
            }
            bytes.toByteArray()
        }
    }

    private fun requireEntry(path: String): Pair<MutableMap<String, Entry>, Entry> {
        for (index in leases.values) {
            val entry = index[path] ?: continue
            return index to entry
        }
        throw IOException("File selection expired")
    }

    private fun fileEntry(uri: Uri): Entry? {
        val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }
            ?.takeIf(::safeName)
        val extension = mimeExtensions[resolver.getType(uri)]
        val filename = when {
            name == null && extension != null -> "document.$extension"
            name != null && extension != null && '.' !in name -> "$name.$extension"
            else -> name
        } ?: return null
        return Entry(uri, filename)
    }

    private fun treeEntry(uri: Uri): Entry {
        if (uri.scheme != "content" || !DocumentsContract.isTreeUri(uri)) {
            throw IOException("Expected a document tree")
        }
        val node = DocumentsContract.buildDocumentUriUsingTree(uri, DocumentsContract.getTreeDocumentId(uri))
        val folder = fileEntry(node) ?: throw IOException("Unavailable directory")
        return folder.copy(tree = uri, directory = true)
    }

    private fun readTree(folder: Entry): List<Entry> {
        val tree = folder.tree
        if (!folder.directory || tree == null) throw IOException("Expected a directory")
        val id = DocumentsContract.getDocumentId(folder.uri)
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
        return resolver.query(
            children,
            arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE),
            null,
            null,
            null,
        )?.use { cursor ->
            buildList {
                while (cursor.moveToNext()) {
                    val childId = cursor.getString(0) ?: continue
                    val name = cursor.getString(1)?.takeIf(::safeName) ?: continue
                    add(
                        Entry(
                            DocumentsContract.buildDocumentUriUsingTree(tree, childId),
                            name,
                            tree,
                            cursor.getString(2) == Document.MIME_TYPE_DIR,
                        ),
                    )
                }
            }
        } ?: throw IOException("Unavailable directory")
    }

    fun exportDirectory(path: String, target: Uri) {
        val source = File(path).canonicalFile
        if (!source.isUnder(cacheRoot) || !source.isDirectory || !safeName(source.name)) {
            throw IOException("Expected a staged directory")
        }
        val root = treeEntry(target)
        val output = create(root.uri, Document.MIME_TYPE_DIR, source.name)
        try {
            publishChildren(source, output)
        } catch (error: Exception) {
            runCatching { DocumentsContract.deleteDocument(resolver, output) }
            throw error
        }
    }

    fun saveFile(bytes: ByteArray, uri: Uri): String? {
        if (uri.scheme != "content") throw IOException("Invalid output document")
        try {
            val output = resolver.openOutputStream(uri) ?: throw IOException("Cannot write document")
            output.use { it.write(bytes) }
        } catch (error: Exception) {
            runCatching { DocumentsContract.deleteDocument(resolver, uri) }
            throw error
        }
        return runCatching { fileEntry(uri)?.name }.getOrNull()
    }

    private fun publishChildren(source: File, target: Uri) {
        val children = source.listFiles() ?: throw IOException("Cannot read staged directory")
        for (child in children) {
            if (child != child.canonicalFile || !safeName(child.name)) {
                throw IOException("Invalid staged entry")
            }
            if (child.isDirectory) {
                publishChildren(child, create(target, Document.MIME_TYPE_DIR, child.name))
            } else if (child.isFile) {
                val extension = child.extension.lowercase()
                val type = MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
                    ?: "application/octet-stream"
                val uri = create(target, type, child.name)
                val stream = resolver.openOutputStream(uri) ?: throw IOException("Cannot write document")
                stream.use { output -> child.inputStream().use { it.copyTo(output) } }
            }
        }
    }

    private fun create(parent: Uri, type: String, name: String): Uri {
        var child = DocumentsContract.createDocument(resolver, parent, type, name)
            ?: throw IOException("Cannot create document")
        // A provider may rewrite names. A renamed child would break backup
        // manifest paths and the relative image links in exported Markdown.
        try {
            if (fileEntry(child)?.name != name) {
                // Some Android providers append their preferred MIME extension.
                // Rename only the item created by this export.
                val renamed = DocumentsContract.renameDocument(resolver, child, name)
                if (renamed != null) child = renamed
                if (fileEntry(child)?.name != name) throw IOException("Provider changed the name")
            }
        } catch (error: Exception) {
            runCatching { DocumentsContract.deleteDocument(resolver, child) }
            throw error
        }
        return child
    }

    fun importBackup(tree: Uri, notesOnly: Boolean): Map<String, String> {
        val root = treeEntry(tree)
        val name = if (notesOnly) "notes-backup.json" else "backup.json"
        val manifest = readTree(root).singleOrNull { !it.directory && it.name == name }
            ?: throw IOException("Backup manifest missing")
        val token = UUID.randomUUID().toString()
        val stage = File(cacheRoot, "manjian-saf-restore-$token")
        if (!stage.mkdir()) throw IOException("Cannot stage backup")
        try {
            val localManifest = File(stage, name)
            copyTo(manifest.uri, localManifest, maxBytes = 32L * 1024 * 1024)
            val json = JSONObject(localManifest.readText())
            val paths = if (notesOnly) {
                if (json.getString("format") != "manjian-notes-backup") throw IOException("Wrong backup")
                val assets = json.getJSONObject("assets")
                assets.keys().asSequence().map { assets.getJSONObject(it).getString("path") }.toSet()
            } else {
                if (json.getString("format") != "manjian-library-backup") throw IOException("Wrong backup")
                json.getJSONObject("files").keys().asSequence().toSet()
            }
            val directories = mutableMapOf("" to root)
            val children = mutableMapOf<String, Map<String, List<Entry>>>()
            for (relative in paths) {
                val parts = relative.split('/')
                if (relative == name || parts.size > 32 || parts.any { !safeName(it) }) {
                    throw IOException("Invalid backup path")
                }
                var directory = ""
                for ((index, part) in parts.withIndex()) {
                    val parent = directories.getValue(directory)
                    val siblings = children.getOrPut(directory) { readTree(parent).groupBy(Entry::name) }
                    val item = siblings[part]?.singleOrNull() ?: throw IOException("Backup entry missing")
                    directory = if (directory.isEmpty()) part else "$directory/$part"
                    val target = File(stage, directory)
                    if (index == parts.lastIndex) {
                        if (item.directory) throw IOException("Invalid backup file")
                        copyTo(item.uri, target)
                    } else {
                        if (!item.directory) throw IOException("Invalid backup directory")
                        if (directories.putIfAbsent(directory, item) == null && !target.mkdir()) {
                            throw IOException("Cannot create staging directory")
                        }
                    }
                }
            }
            restoreProjects[token] = stage
            return mapOf("path" to stage.path, "token" to token)
        } catch (error: Exception) {
            stage.deleteRecursively()
            throw error
        }
    }

    fun releaseImport(token: String) {
        val stage = restoreProjects[token] ?: return
        if (!stage.deleteRecursively()) throw IOException("Cannot delete staged backup")
        restoreProjects.remove(token)
    }

    private fun copyTo(source: Uri, target: File, maxBytes: Long = Long.MAX_VALUE) {
        val stream = resolver.openInputStream(source) ?: throw IOException("Cannot open document")
        stream.use { input ->
            target.outputStream().use { output ->
                val buffer = ByteArray(64 * 1024)
                var remaining = maxBytes
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    remaining -= count
                    if (remaining < 0) throw IOException("Document exceeds its size limit")
                    output.write(buffer, 0, count)
                }
            }
        }
    }

    private fun File.isUnder(root: File) = path.startsWith(root.path + File.separator)

    companion object {
        private const val ALIAS_ROOT = "/__manjian_android_saf__"
        private const val MAX_ARTWORK_BYTES = 40 * 1024 * 1024

        fun isAlias(path: String?) = path?.startsWith("$ALIAS_ROOT/") == true

        fun validJsonFilename(name: String) =
            name.length in 6..128 && name.endsWith(".json", ignoreCase = true) && safeName(name)

        private fun safeName(name: String) = name.isNotBlank() && name != "." && name != ".." &&
            name.none { it == '/' || it == '\\' || it.isISOControl() }

        private fun digest(value: String) = MessageDigest.getInstance("SHA-256")
            .digest(value.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }

        private val mimeExtensions = mapOf(
            "application/pdf" to "pdf",
            "application/epub+zip" to "epub",
            "application/x-cbz" to "cbz",
            "application/vnd.comicbook+zip" to "cbz",
            "application/x-mobipocket-ebook" to "mobi",
        )
    }
}
