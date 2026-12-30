package io.github.geotagauthenticator.geotag_capture

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    // Secure hardware can take seconds, so keep it off the main thread.
    private val worker = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "geotag/device_key")
            .setMethodCallHandler { call, result ->
                val task: () -> Any = when (call.method) {
                    "publicKey" -> DeviceKey::describe
                    "sign" -> ({ DeviceKey.sign(call.arguments as ByteArray) })
                    else -> return@setMethodCallHandler result.notImplemented()
                }
                worker.execute {
                    try {
                        val value = task()
                        runOnUiThread { result.success(value) }
                    } catch (e: Exception) {
                        runOnUiThread { result.error("device_key", e.message, null) }
                    }
                }
            }
    }

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }
}
