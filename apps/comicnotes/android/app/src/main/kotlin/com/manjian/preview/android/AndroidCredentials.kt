package com.manjian.preview.android

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.security.keystore.UserNotAuthenticatedException
import android.util.AtomicFile
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.io.OutputStream
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal class AndroidCredentialException(val code: String) : Exception()

/** AndroidKeyStore owns the AES key. Device/app backups omit the ciphertext. */
internal class AndroidCredentials(context: Context) {
    private val root = File(context.noBackupFilesDir, "manjian-credentials")

    fun perform(method: String, key: String, value: String?): String? {
        if (!key.startsWith("comicnotes/") || key.length > 4096) {
            throw AndroidCredentialException("denied")
        }
        val name = MessageDigest.getInstance("SHA-256").digest(key.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
        val file = AtomicFile(File(root, name))
        return try {
            when (method) {
                "read" -> read(file, key)
                "write" -> {
                    write(file, key, value ?: throw AndroidCredentialException("writeFailed"))
                    null
                }
                "delete" -> {
                    file.delete()
                    if (file.baseFile.exists()) throw IOException("Credential persists")
                    null
                }
                else -> throw AndroidCredentialException("unavailable")
            }
        } catch (error: AndroidCredentialException) {
            throw error
        } catch (_: UserNotAuthenticatedException) {
            throw AndroidCredentialException("locked")
        } catch (_: Exception) {
            throw AndroidCredentialException(
                when (method) {
                    "write" -> "writeFailed"
                    "delete" -> "deleteFailed"
                    else -> "corrupt"
                },
            )
        }
    }

    private fun read(file: AtomicFile, key: String): String? {
        val record = try {
            file.readFully()
        } catch (_: FileNotFoundException) {
            return null
        }
        if (record.size < 1 + IV_LENGTH + 16 || record[0] != VERSION) {
            throw AndroidCredentialException("corrupt")
        }
        val cipher = Cipher.getInstance(CIPHER)
        cipher.init(
            Cipher.DECRYPT_MODE,
            encryptionKey(create = false),
            GCMParameterSpec(128, record, 1, IV_LENGTH),
        )
        cipher.updateAAD(key.toByteArray(Charsets.UTF_8))
        return cipher.doFinal(record, 1 + IV_LENGTH, record.size - 1 - IV_LENGTH).toString(Charsets.UTF_8)
    }

    private fun write(file: AtomicFile, key: String, value: String) {
        val plain = value.toByteArray(Charsets.UTF_8)
        val cipher = Cipher.getInstance(CIPHER)
        cipher.init(Cipher.ENCRYPT_MODE, encryptionKey(create = true))
        cipher.updateAAD(key.toByteArray(Charsets.UTF_8))
        if (cipher.iv.size != IV_LENGTH) throw IOException("Unexpected IV size")
        val encrypted = cipher.doFinal(plain)
        if (!root.isDirectory && !root.mkdirs()) throw IOException("Cannot create credential storage")
        val out = file.startWrite()
        try {
            out.writeRecord(cipher.iv, encrypted)
            file.finishWrite(out)
        } catch (error: Exception) {
            file.failWrite(out)
            throw error
        }
    }

    private fun OutputStream.writeRecord(iv: ByteArray, encrypted: ByteArray) {
        write(VERSION.toInt())
        write(iv)
        write(encrypted)
    }

    private fun encryptionKey(create: Boolean): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = store.getKey(ALIAS, null)
        if (existing is SecretKey) return existing
        if (!create || existing != null) throw AndroidCredentialException("corrupt")
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setKeySize(256)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build(),
        )
        return generator.generateKey()
    }

    private companion object {
        const val VERSION: Byte = 1
        const val ALIAS = "manjian-credentials-v1"
        const val CIPHER = "AES/GCM/NoPadding"
        const val IV_LENGTH = 12
    }
}
