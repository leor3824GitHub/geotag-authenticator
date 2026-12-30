package io.github.geotagauthenticator.geotag_capture

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    // Secure hardware can take seconds, so keep it off the main thread.
    private val worker = Executors.newSingleThreadExecutor()

    // Asking Google Play can take longer still, and must not hold up signing.
    private val attestation = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "geotag/device_key")
            .setMethodCallHandler { call, result ->
                val task: () -> Any? = when (call.method) {
                    "publicKey" -> DeviceKey::describe
                    "phoneIdHash" -> ({ PhoneId.hash(applicationContext) })
                    "sign" -> ({ DeviceKey.sign(call.arguments as ByteArray) })
                    else -> return@setMethodCallHandler result.notImplemented()
                }
                worker.answer(result, "device_key", task)
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "geotag/attestation")
            .setMethodCallHandler { call, result ->
                if (call.method != "token") return@setMethodCallHandler result.notImplemented()
                val cloudProject = call.argument<Number>("cloudProject")!!.toLong()
                val requestHash = call.argument<String>("requestHash")!!
                attestation.answer(result, "attestation") {
                    PlayIntegrity.token(applicationContext, cloudProject, requestHash)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "geotag/language")
            .setMethodCallHandler { call, result ->
                if (call.method != "openSettings") return@setMethodCallHandler result.notImplemented()
                try {
                    openLanguageSettings()
                    result.success(null)
                } catch (e: ActivityNotFoundException) {
                    result.error("language", e.message, null)
                }
            }
    }

    /** Runs a slow task off the main thread, and answers Flutter on it. */
    private fun ExecutorService.answer(result: MethodChannel.Result, errorCode: String, task: () -> Any?) = execute {
        try {
            val value = task()
            runOnUiThread { result.success(value) }
        } catch (e: Exception) {
            runOnUiThread { result.error(errorCode, e.message, null) }
        }
    }

    /** This app's language on Android 13 and later; older versions only have the whole phone's. */
    private fun openLanguageSettings() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            try {
                val app = Uri.fromParts("package", packageName, null)
                return startActivity(Intent(Settings.ACTION_APP_LOCALE_SETTINGS, app))
            } catch (_: ActivityNotFoundException) {
                // Some phones leave this screen out.
            }
        }
        startActivity(Intent(Settings.ACTION_LOCALE_SETTINGS))
    }

    override fun onDestroy() {
        worker.shutdown()
        attestation.shutdown()
        super.onDestroy()
    }
}
