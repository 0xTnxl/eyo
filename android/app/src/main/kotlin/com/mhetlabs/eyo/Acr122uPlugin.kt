package com.mhetlabs.eyo

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbDeviceConnection
import android.hardware.usb.UsbEndpoint
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Talks to an ACS ACR122U over Android USB host. Pseudo APDUs (FF CA, FF 82, FF 86,
 * FF B0, FF D6) are wrapped in CCID PC_to_RDR_Escape (0x6B) as described in API-ACR122U-2.03.
 */
class Acr122uPlugin(private val context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL = "com.mhetlabs.eyo/acr122u"
        const val VENDOR_ID = 0x072F
        const val PRODUCT_ID = 0x2200
        private const val ACTION_PERMISSION = "com.mhetlabs.eyo.USB_PERMISSION"
        private const val TIMEOUT_MS = 3000
    }

    private val usb = context.getSystemService(Context.USB_SERVICE) as UsbManager
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var seq = 0
    private var connection: UsbDeviceConnection? = null
    private var iface: UsbInterface? = null
    private var bulkIn: UsbEndpoint? = null
    private var bulkOut: UsbEndpoint? = null
    private var pendingPermission: MethodChannel.Result? = null

    private val permissionReceiver = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context, intent: Intent) {
            if (intent.action != ACTION_PERMISSION) return
            val granted = intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false)
            pendingPermission?.success(granted)
            pendingPermission = null
        }
    }

    init {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler(this)
        val filter = IntentFilter(ACTION_PERMISSION)
        if (Build.VERSION.SDK_INT >= 33) {
            context.registerReceiver(permissionReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            context.registerReceiver(permissionReceiver, filter)
        }
    }

    private fun findDevice(): UsbDevice? =
        usb.deviceList.values.firstOrNull { it.vendorId == VENDOR_ID && it.productId == PRODUCT_ID }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "listReaders" -> {
                val list = usb.deviceList.values
                    .filter { it.vendorId == VENDOR_ID && it.productId == PRODUCT_ID }
                    .map {
                        mapOf(
                            "name" to (it.productName ?: "ACR122U"),
                            "deviceName" to it.deviceName,
                            "hasPermission" to usb.hasPermission(it),
                        )
                    }
                result.success(list)
            }
            "requestPermission" -> requestPermission(result)
            "readUid" -> async(result) {
                val resp = transmit(byteArrayOf(0xFF.toByte(), 0xCA.toByte(), 0, 0, 0))
                checkOk(resp, "No card on reader")
                resp.copyOf(resp.size - 2)
            }
            "readBlock" -> {
                val block = call.argument<Int>("block") ?: 4
                val key = call.argument<ByteArray>("key") ?: ByteArray(6) { 0xFF.toByte() }
                async(result) {
                    authenticate(block, key)
                    val resp = transmit(
                        byteArrayOf(0xFF.toByte(), 0xB0.toByte(), 0, block.toByte(), 16)
                    )
                    checkOk(resp, "Read failed")
                    resp.copyOf(resp.size - 2)
                }
            }
            "writeBlock" -> {
                val block = call.argument<Int>("block") ?: 4
                val data = call.argument<ByteArray>("data")
                val key = call.argument<ByteArray>("key") ?: ByteArray(6) { 0xFF.toByte() }
                if (block < 4 || (block + 1) % 4 == 0) {
                    result.error("bad_args", "Refusing to write block $block (manufacturer or sector trailer)", null)
                    return
                }
                if (data == null || data.size != 16) {
                    result.error("bad_args", "data must be 16 bytes", null)
                    return
                }
                async(result) {
                    authenticate(block, key)
                    val apdu = byteArrayOf(0xFF.toByte(), 0xD6.toByte(), 0, block.toByte(), 16) + data
                    checkOk(transmit(apdu), "Write failed")
                    true
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun requestPermission(result: MethodChannel.Result) {
        val device = findDevice()
        if (device == null) {
            result.error("no_reader", "ACR122U not connected", null)
            return
        }
        if (usb.hasPermission(device)) {
            result.success(true)
            return
        }
        pendingPermission = result
        val flags = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
        val pi = PendingIntent.getBroadcast(
            context, 0, Intent(ACTION_PERMISSION).setPackage(context.packageName), flags
        )
        usb.requestPermission(device, pi)
    }

    private fun async(result: MethodChannel.Result, block: () -> Any) {
        io.execute {
            try {
                val value = block()
                main.post { result.success(value) }
            } catch (e: Exception) {
                main.post { result.error("reader_error", e.message ?: "Reader error", null) }
            }
        }
    }

    private fun open() {
        if (connection != null) return
        val device = findDevice() ?: throw IllegalStateException("ACR122U not connected")
        if (!usb.hasPermission(device)) throw IllegalStateException("USB permission not granted")
        var chosen: UsbInterface? = null
        var inEp: UsbEndpoint? = null
        var outEp: UsbEndpoint? = null
        for (i in 0 until device.interfaceCount) {
            val itf = device.getInterface(i)
            var bi: UsbEndpoint? = null
            var bo: UsbEndpoint? = null
            for (e in 0 until itf.endpointCount) {
                val ep = itf.getEndpoint(e)
                if (ep.type == UsbConstants.USB_ENDPOINT_XFER_BULK) {
                    if (ep.direction == UsbConstants.USB_DIR_IN) bi = ep else bo = ep
                }
            }
            if (bi != null && bo != null) {
                chosen = itf; inEp = bi; outEp = bo; break
            }
        }
        if (chosen == null) throw IllegalStateException("No bulk endpoints on reader")
        val conn = usb.openDevice(device) ?: throw IllegalStateException("Cannot open reader")
        if (!conn.claimInterface(chosen, true)) {
            conn.close()
            throw IllegalStateException("Cannot claim reader interface")
        }
        connection = conn; iface = chosen; bulkIn = inEp; bulkOut = outEp
    }

    private fun close() {
        iface?.let { connection?.releaseInterface(it) }
        connection?.close()
        connection = null; iface = null; bulkIn = null; bulkOut = null
    }

    @Synchronized
    private fun transmit(apdu: ByteArray): ByteArray {
        try {
            open()
            val conn = connection!!
            val msg = ByteArray(10 + apdu.size)
            msg[0] = 0x6B
            msg[1] = (apdu.size and 0xFF).toByte()
            msg[2] = ((apdu.size shr 8) and 0xFF).toByte()
            val s = (seq++ and 0xFF).toByte()
            msg[6] = s
            System.arraycopy(apdu, 0, msg, 10, apdu.size)
            val sent = conn.bulkTransfer(bulkOut, msg, msg.size, TIMEOUT_MS)
            if (sent < 0) throw IllegalStateException("USB write failed")
            val buf = ByteArray(300)
            repeat(5) {
                val n = conn.bulkTransfer(bulkIn, buf, buf.size, TIMEOUT_MS)
                if (n < 10) throw IllegalStateException("USB read failed")
                val type = buf[0].toInt() and 0xFF
                if (type == 0x83 && buf[6] == s) {
                    val len = (buf[1].toInt() and 0xFF) or ((buf[2].toInt() and 0xFF) shl 8)
                    return buf.copyOfRange(10, 10 + minOf(len, n - 10))
                }
            }
            throw IllegalStateException("No response from reader")
        } catch (e: Exception) {
            close()
            throw e
        }
    }

    private fun checkOk(resp: ByteArray, message: String) {
        if (resp.size < 2 || resp[resp.size - 2] != 0x90.toByte() || resp[resp.size - 1] != 0.toByte()) {
            throw IllegalStateException(message)
        }
    }

    private fun authenticate(block: Int, key: ByteArray) {
        val load = byteArrayOf(0xFF.toByte(), 0x82.toByte(), 0, 0, 6) + key
        checkOk(transmit(load), "Load key failed")
        val auth = byteArrayOf(
            0xFF.toByte(), 0x86.toByte(), 0, 0, 5, 1, 0, block.toByte(), 0x60, 0
        )
        checkOk(transmit(auth), "Card authentication failed")
    }

    fun dispose() {
        try { context.unregisterReceiver(permissionReceiver) } catch (_: Exception) {}
        close()
        io.shutdown()
    }
}
