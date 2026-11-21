package com.manjian.preview.android

import android.content.Context
import android.net.Uri
import androidx.core.content.FileProvider
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.util.UUID

class ManjianShareProvider : FileProvider()

internal class AndroidImages(private val context: Context) {
    private val staging = File(context.cacheDir, "shared-reader-images")

    fun stagePng(png: ByteArray): Uri {
        if (!staging.isDirectory && !staging.mkdirs()) throw IOException("Cannot stage image")
        val minimumTime = System.currentTimeMillis() - 24 * 60 * 60 * 1000
        var retainedBytes = 0L
        for (existing in staging.listFiles().orEmpty()) {
            if (existing.lastModified() < minimumTime && existing.delete()) continue
            retainedBytes += existing.length()
        }
        if (retainedBytes + png.size > MAX_CACHE_BYTES) throw IOException("Image cache is full")
        val file = File(staging, "Manjian-${UUID.randomUUID()}.png")
        try {
            file.writeBytes(png)
            return FileProvider.getUriForFile(context, "${context.packageName}.shared-images", file)
        } catch (error: Exception) {
            file.delete()
            throw error
        }
    }

    companion object {
        private const val MAX_IMAGE_BYTES = 64 * 1024 * 1024
        private const val MAX_CACHE_BYTES = 256L * 1024 * 1024
        private val signature = byteArrayOf(-119, 80, 78, 71, 13, 10, 26, 10)

        fun validPng(png: ByteArray?): Boolean {
            if (png == null || png.size !in 24..MAX_IMAGE_BYTES ||
                !signature.indices.all { png[it] == signature[it] }
            ) return false
            val header = ByteBuffer.wrap(png, 8, 16)
            if (header.int != 13 || header.int != 0x49484452) return false // IHDR
            val width = header.int
            val height = header.int
            return width in 1..16384 && height in 1..16384 && width.toLong() * height <= 64_000_000L
        }

        fun pngName(requested: String?): String {
            val name = requested.orEmpty().filterNot { it == '/' || it == '\\' || it.isISOControl() }
            if (name.isBlank()) return "Manjian.png"
            val stem = if (name.endsWith(".png", ignoreCase = true)) name.dropLast(4) else name
            return "${stem.ifBlank { "Manjian" }.take(100)}.png"
        }
    }
}
