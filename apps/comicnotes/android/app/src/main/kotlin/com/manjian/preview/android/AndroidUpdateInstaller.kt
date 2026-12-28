package com.manjian.preview.android

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Process
import android.provider.Settings
import android.system.Os
import android.system.OsConstants
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.Executor

class ManjianUpdateProvider : FileProvider()

internal class AndroidUpdateInstaller(
    private val activity: Activity,
    private val worker: Executor,
) : MethodChannel.MethodCallHandler {
    private val manager get() = activity.packageManager

    override fun onMethodCall(call: MethodCall, reply: MethodChannel.Result) {
        if (call.method != "install") {
            reply.notImplemented()
            return
        }
        worker.execute {
            val apk = try {
                verify(call)
            } catch (_: Exception) {
                null
            }
            activity.runOnUiThread {
                if (apk == null) {
                    reply.error("invalid_package", null, null)
                    return@runOnUiThread
                }
                try {
                    check(!activity.isFinishing && !activity.isDestroyed)
                    if (!manager.canRequestPackageInstalls()) {
                        // Only the user may grant this permission. Recheck the file
                        // and permission on the next explicit installation attempt.
                        activity.startActivity(
                            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}")),
                        )
                        reply.error("permission", null, null)
                    } else {
                        launchInstaller(apk)
                        reply.success(null)
                    }
                } catch (_: Exception) {
                    reply.error("installer", null, null)
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun verify(call: MethodCall): File {
        val version = requireNotNull(call.argument<String>("version"))
        val build = requireNotNull(call.argument<Int>("build"))
        val expected = requireNotNull(call.argument<String>("sha256"))
        val apk = File(requireNotNull(call.argument<String>("path")))
        val directory = requireNotNull(apk.parentFile)
        val root = File(activity.cacheDir, "manjian-updates")
        require(directory.parentFile == root && directory.name.matches(Regex("install-[A-Za-z0-9_-]{6,128}")))
        val canonicalRoot = File(activity.cacheDir.canonicalFile, root.name)
        require(apk.canonicalFile == File(canonicalRoot, "${directory.name}/${apk.name}"))
        require(version.matches(Regex("""(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})""")))
        require(build > 0 && apk.name == "Manjian-$version+$build-android-arm64.apk")
        require(expected.matches(Regex("[a-f0-9]{64}")))
        val initial = Os.lstat(apk.path)
        require(OsConstants.S_ISREG(initial.st_mode) && initial.st_nlink == 1L &&
            initial.st_uid == Process.myUid() && initial.st_size in 1L..536_870_912L)
        val digest = MessageDigest.getInstance("SHA-256")
        apk.inputStream().use { stream ->
            val bytes = ByteArray(256 * 1024)
            var total = 0L
            while (true) {
                val count = stream.read(bytes)
                if (count == -1) break
                total += count
                require(total <= initial.st_size)
                digest.update(bytes, 0, count)
            }
            require(total == initial.st_size)
        }
        require(digest.digest().joinToString("") { "%02x".format(it) } == expected)

        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
            else PackageManager.GET_SIGNATURES
        val installed = manager.getPackageInfo(activity.packageName, flags)
        val update = requireNotNull(manager.getPackageArchiveInfo(apk.path, flags))
        require(update.packageName == installed.packageName && update.versionName == version)
        // Flutter's split-per-ABI arm64 releases use the shared build plus 2000.
        require(versionCode(update) == 2000L + build && versionCode(update) > versionCode(installed))
        val expectedSigners = signers(installed)
        require(expectedSigners.isNotEmpty() && expectedSigners == signers(update))
        val checked = Os.lstat(apk.path)
        require(initial.st_ino == checked.st_ino && initial.st_dev == checked.st_dev &&
            initial.st_size == checked.st_size && initial.st_ctime == checked.st_ctime &&
            checked.st_nlink == 1L)
        return apk
    }

    @Suppress("DEPRECATION")
    private fun versionCode(info: PackageInfo) =
        if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()

    @Suppress("DEPRECATION")
    private fun signers(info: PackageInfo) = if (Build.VERSION.SDK_INT >= 28) {
        info.signingInfo?.apkContentsSigners.orEmpty().toSet()
    } else {
        info.signatures.orEmpty().toSet()
    }

    @Suppress("DEPRECATION")
    private fun launchInstaller(apk: File) {
        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", apk)
        val intent = Intent(Intent.ACTION_INSTALL_PACKAGE)
            .setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        val flags = PackageManager.MATCH_DEFAULT_ONLY or PackageManager.MATCH_SYSTEM_ONLY
        val installer = manager.queryIntentActivities(intent, flags).first { it.activityInfo.exported }
        intent.setClassName(installer.activityInfo.packageName, installer.activityInfo.name)
        activity.startActivity(intent)
    }
}
