package com.mhetlabs.eyo

import android.content.Intent
import android.hardware.usb.UsbManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var acr122u: Acr122uPlugin? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        acr122u = Acr122uPlugin(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        // Launched by the USB_DEVICE_ATTACHED intent filter: tell Dart a reader is present.
        handleUsbIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleUsbIntent(intent)
    }

    private fun handleUsbIntent(intent: Intent?) {
        if (intent?.action == UsbManager.ACTION_USB_DEVICE_ATTACHED) acr122u?.notifyAttached()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        acr122u?.dispose()
        acr122u = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
