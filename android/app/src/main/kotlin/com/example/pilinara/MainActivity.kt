package com.example.pilinara

import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Intent
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.WindowManager.LayoutParams
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private lateinit var methodChannel: MethodChannel

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "PiliNara")
        methodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "openOfficialAppLogin" -> {
                    try {
                        result.success(openOfficialAppLogin(call.argument<String>("uri")))
                    } catch (e: SecurityException) {
                        result.error("SECURITY", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun openOfficialAppLogin(link: String?): Boolean {
        if (link.isNullOrBlank()) return false
        val baseIntent = Intent(Intent.ACTION_VIEW, Uri.parse(link)).apply {
            addCategory(Intent.CATEGORY_BROWSABLE)
        }
        for (officialPackage in OFFICIAL_APP_PACKAGES) {
            try {
                startActivity(Intent(baseIntent).setPackage(officialPackage))
                return true
            } catch (_: ActivityNotFoundException) {
            } catch (_: SecurityException) {
            }
        }
        val handlers = packageManager.queryIntentActivities(baseIntent, 0)
            .filter { it.activityInfo.packageName != packageName }
        if (handlers.isEmpty()) return false
        return try {
            if (handlers.size == 1) {
                val activityInfo = handlers.first().activityInfo
                startActivity(
                    Intent(baseIntent).setComponent(
                        ComponentName(activityInfo.packageName, activityInfo.name)
                    )
                )
            } else {
                val chooser = Intent.createChooser(baseIntent, null)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    chooser.putExtra(
                        Intent.EXTRA_EXCLUDE_COMPONENTS,
                        arrayOf(ComponentName(this, MainActivity::class.java))
                    )
                }
                startActivity(chooser)
            }
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        }
    }

    companion object {
        private val OFFICIAL_APP_PACKAGES = listOf(
            "tv.danmaku.bili",
            "tv.danmaku.bilibilihd",
            "com.bilibili.app.in",
        )
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        if (AndroidHelper.isFoldable) {
            AndroidHelper.ToDart.onConfigurationChanged?.run()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes.layoutInDisplayCutoutMode =
                LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        AndroidHelper.ToDart.onUserLeaveHint?.run()
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration?
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        AndroidHelper.isPipMode = isInPictureInPictureMode
        methodChannel.invokeMethod("onPipChanged", isInPictureInPictureMode)
    }
}
