package com.opensource.admin

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "xiaoheifs/app_update")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "wifi" -> {
                        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                        val caps = cm.getNetworkCapabilities(cm.activeNetwork)
                        result.success(caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true &&
                            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED))
                    }
                    "install" -> {
                        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
                            try {
                                startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                                result.success("permission")
                            } catch (_: Exception) {
                                result.error("permission", null, null)
                            }
                            return@setMethodCallHandler
                        }
                        val file = File(call.argument<String>("path") ?: "")
                        val sha = call.argument<String>("sha256")
                        val code = call.argument<Int>("code")
                        Thread {
                            try {
                                install(file, requireNotNull(sha), requireNotNull(code))
                                runOnUiThread { result.success("submitted") }
                            } catch (_: SecurityException) {
                                runOnUiThread { result.error("signature", null, null) }
                            } catch (_: Exception) {
                                runOnUiThread { result.error("install", null, null) }
                            }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }
    }

    @Suppress("DEPRECATION")
    private fun install(file: File, sha: String, code: Int) {
        require(sha.matches(Regex("[a-f0-9]{64}")) && file.canonicalFile == File(cacheDir, "updates/$sha.apk"))
        val apk = requireNotNull(packageManager.getPackageArchiveInfo(file.path, PackageManager.GET_SIGNATURES))
        val current = packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNATURES)
        require(apk.packageName == packageName && apk.versionCode == code && code > current.versionCode)
        val signers = apk.signatures
        if (signers.isNullOrEmpty() || signers.toSet() != current.signatures?.toSet()) throw SecurityException()
        val installer = packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(packageName)
        if (Build.VERSION.SDK_INT >= 31) {
            params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_REQUIRED)
        }
        val id = installer.createSession(params)
        try {
            installer.openSession(id).use { session ->
                val digest = MessageDigest.getInstance("SHA-256")
                session.openWrite("base.apk", 0, file.length()).use { out ->
                    file.inputStream().use { input ->
                        val data = ByteArray(65536)
                        while (true) {
                            val count = input.read(data)
                            if (count < 0) break
                            digest.update(data, 0, count)
                            out.write(data, 0, count)
                        }
                    }
                    session.fsync(out)
                }
                require(digest.digest().joinToString("") { "%02x".format(it) } == sha)
                val intent = Intent(this, InstallResult::class.java)
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                    (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
                session.commit(PendingIntent.getBroadcast(this, id, intent, flags).intentSender)
            }
        } catch (e: Exception) {
            installer.abandonSession(id)
            throw e
        }
    }
}

class InstallResult : BroadcastReceiver() {
    @Suppress("DEPRECATION")
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                val confirm = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT) ?: return
                try {
                    context.startActivity(confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                } catch (_: Exception) {
                    Toast.makeText(context, "请返回应用重新确认安装", Toast.LENGTH_LONG).show()
                }
            }
            PackageInstaller.STATUS_SUCCESS -> Unit
            else -> Toast.makeText(context, "安装已取消或未能完成", Toast.LENGTH_LONG).show()
        }
    }
}
