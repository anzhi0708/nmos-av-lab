package com.nmoslab.nmos_platform

import android.app.Activity
import android.content.Context
import android.net.wifi.WifiManager
import android.os.Build
import android.view.WindowManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Native bridge for Android Wi-Fi MulticastLock and keep-screen-on.
 *
 * MulticastLock is reference-counted by the framework; this plugin only
 * acquires/releases the single lock it owns and releases it on detach.
 */
class NmosPlatformPlugin :
    FlutterPlugin,
    ActivityAware,
    MethodChannel.MethodCallHandler {

    private var appContext: Context? = null
    private var activity: Activity? = null
    private var channel: MethodChannel? = null
    private var multicastLock: WifiManager.MulticastLock? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL_NAME)
        channel?.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        releaseMulticastLock()
        channel?.setMethodCallHandler(null)
        channel = null
        appContext = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivity() {
        activity = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setMulticastLock" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                result.success(setMulticastLock(enabled))
            }
            "setKeepScreenOn" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                result.success(setKeepScreenOn(enabled))
            }
            "getAndroidSdkInt" -> result.success(Build.VERSION.SDK_INT)
            "getPlatformVersion" -> result.success("Android ${Build.VERSION.RELEASE}")
            else -> result.notImplemented()
        }
    }

    private fun setMulticastLock(enabled: Boolean): Boolean {
        return try {
            if (enabled) {
                if (multicastLock == null) {
                    val wifi = appContext?.applicationContext
                        ?.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                        ?: return false
                    val lock = wifi.createMulticastLock("NmosAvLabMulticast")
                    lock.setReferenceCounted(false)
                    lock.acquire()
                    multicastLock = lock
                }
                multicastLock?.isHeld == true
            } else {
                releaseMulticastLock()
                false
            }
        } catch (e: SecurityException) {
            false
        } catch (e: Exception) {
            false
        }
    }

    private fun releaseMulticastLock() {
        try {
            val lock = multicastLock
            if (lock != null && lock.isHeld) {
                lock.release()
            }
        } catch (_: Exception) {
        }
        multicastLock = null
    }

    private fun setKeepScreenOn(enabled: Boolean): Boolean {
        val act = activity ?: return false
        try {
            act.runOnUiThread {
                if (enabled) {
                    act.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                } else {
                    act.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
            }
            return true
        } catch (e: Exception) {
            return false
        }
    }

    companion object {
        private const val CHANNEL_NAME = "com.nmoslab.nmos_platform/methods"
    }
}
