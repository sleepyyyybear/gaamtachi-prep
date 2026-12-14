package com.gaamtachi.gaamtachi

import android.content.pm.PackageManager
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Standard Flutter activity plus one switch: while "Hide the app when I leave it" is on,
 * the window is marked secure, so Android shows a blank picture in the recent-apps list
 * and blocks screenshots and screen recording of the app.
 */
class MainActivity : FlutterActivity() {
    @Suppress("DEPRECATION")
    private fun appMetadata() =
        packageManager.getApplicationInfo(packageName, PackageManager.GET_META_DATA)
            .metaData

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "gaamtachi/privacy")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getSignInConfig" -> result.success(
                        mapOf<String, Any>(
                            "googleServerClientId" to
                                appMetadata()
                                    ?.getString("gaamtachi.googleServerClientId")
                                    .orEmpty()
                                    .trim(),
                            "appleSignInEnabled" to false,
                            "advisorBaseUrl" to
                                appMetadata()
                                    ?.getString("gaamtachi.advisorBaseUrl")
                                    .orEmpty()
                                    .trim()
                        )
                    )
                    "setSecure" -> {
                        val on = call.argument<Boolean>("on") ?: true
                        runOnUiThread {
                            if (on) {
                                window.setFlags(
                                    WindowManager.LayoutParams.FLAG_SECURE,
                                    WindowManager.LayoutParams.FLAG_SECURE
                                )
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            }
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
