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
 * Talks to an ACS ACR122U over Android USB host (no ACS SDK). The reader is a CCID device.
 * Card commands (PC/SC pseudo APDUs FF CA, FF 82, FF 86, FF B0, FF D6 from API-ACR122U-2.04)
 * are sent as CCID PC_to_RDR_XfrBlock (0x6F) after PC_to_RDR_IccPowerOn (0x62), which is what a
 * PC/SC stack does. If the reader rejects XfrBlock the same APDU is retried through
 * PC_to_RDR_Escape (0x6B) and that transport is remembered. Reader-only commands such as
 * FF 00 48 00 00 (firmware version) always use Escape.
 */
class Acr122uPlugin(private val context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL = "com.mhetlabs.eyo/acr122u"
        const val VENDOR_ID = 0x072F
        const val PRODUCT_ID = 0x2200
        private const val ACTION_PERMISSION = "com.mhetlabs.eyo.USB_PERMISSION"
        private const val TIMEOUT_MS = 3000
        private const val PC_TO_RDR_POWER_ON = 0x62
        private const val PC_TO_RDR_SLOT_STATUS = 0x65
        private const val PC_TO_RDR_XFR_BLOCK = 0x6F
        private const val PC_TO_RDR_ESCAPE = 0x6B
        private const val RDR_TO_PC_DATA_BLOCK = 0x80
        private const val RDR_TO_PC_SLOT_STATUS = 0x81
        private const val RDR_TO_PC_ESCAPE = 0x83
    }

    /** [code] is surfaced to Dart as the PlatformException code. */
    private class ReaderException(val code: String, message: String) : Exception(message)

    private val usb = context.getSystemService(Context.USB_SERVICE) as UsbManager
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var seq = 0
    private var connection: UsbDeviceConnection? = null
    private var iface: UsbInterface? = null
    private var bulkIn: UsbEndpoint? = null
    private var bulkOut: UsbEndpoint? = null
    private var pendingPermission: MethodChannel.Result? = null
    private var useEscape = false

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
                            "vendorId" to it.vendorId,
                            "productId" to it.productId,
                            "interfaces" to it.interfaceCount,
                        )
                    }
                result.success(list)
            }
            "requestPermission" -> requestPermission(result)
            "firmware" -> async(result) {
                val resp = ccid(
                    PC_TO_RDR_ESCAPE, RDR_TO_PC_ESCAPE,
                    byteArrayOf(0xFF.toByte(), 0, 0x48, 0, 0)
                ).data
                String(resp, Charsets.US_ASCII).trim()
            }
            "readUid" -> async(result) {
                if (!powerOnCard()) throw ReaderException("no_card", "No card on reader")
                val resp = transmit(byteArrayOf(0xFF.toByte(), 0xCA.toByte(), 0, 0, 0))
                checkOk(resp, "Could not read the card UID")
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
        pendingPermission?.success(false)
        pendingPermission = result
        // USB permission results need extras added by the system, so the intent must be mutable
        // on API 31+ (and explicit, via setPackage, on API 34+).
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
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
                val code = (e as? ReaderException)?.code ?: "reader_error"
                main.post { result.error(code, e.message ?: "Reader error", null) }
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

    private class CcidResponse(val iccStatus: Int, val data: ByteArray)

    /** One CCID request/response round trip on slot 0. */
    @Synchronized
    private fun ccid(msgType: Int, respType: Int, payload: ByteArray = ByteArray(0)): CcidResponse {
        try {
            open()
            val conn = connection!!
            val msg = ByteArray(10 + payload.size)
            msg[0] = msgType.toByte()
            // dwLength, little endian (bytes 1..4). Byte 5 is the slot, byte 6 the sequence.
            msg[1] = (payload.size and 0xFF).toByte()
            msg[2] = ((payload.size shr 8) and 0xFF).toByte()
            val s = (seq++ and 0xFF).toByte()
            msg[6] = s
            System.arraycopy(payload, 0, msg, 10, payload.size)
            val sent = conn.bulkTransfer(bulkOut, msg, msg.size, TIMEOUT_MS)
            if (sent < 0) throw ReaderException("usb_io", "USB write to the reader failed")
            val buf = ByteArray(300)
            repeat(6) {
                val n = conn.bulkTransfer(bulkIn, buf, buf.size, TIMEOUT_MS)
                if (n < 10) throw ReaderException("usb_io", "USB read from the reader failed or timed out")
                if (buf[6] != s) return@repeat
                val status = buf[7].toInt() and 0xFF
                val cmdStatus = (status shr 6) and 3
                val icc = status and 3
                if (cmdStatus == 2) return@repeat // time extension, wait for the real answer
                val type = buf[0].toInt() and 0xFF
                if (cmdStatus == 1) {
                    if (icc == 2) throw ReaderException("no_card", "No card on reader")
                    throw ReaderException(
                        "ccid_failed",
                        "Reader rejected command 0x%02X (bStatus=%02X bError=%02X)"
                            .format(msgType, status, buf[8].toInt() and 0xFF)
                    )
                }
                if (type != respType) {
                    throw ReaderException("usb_io", "Unexpected CCID response type 0x%02X".format(type))
                }
                val len = (buf[1].toInt() and 0xFF) or ((buf[2].toInt() and 0xFF) shl 8)
                return CcidResponse(icc, buf.copyOfRange(10, 10 + minOf(len, n - 10)))
            }
            throw ReaderException("usb_io", "No response from reader")
        } catch (e: ReaderException) {
            // A missing card is a normal outcome, keep the connection. Anything else resets it.
            if (e.code != "no_card") close()
            throw e
        } catch (e: Exception) {
            close()
            throw e
        }
    }

    /** True when a card is on the reader and has been powered on (ATR received). */
    private fun powerOnCard(): Boolean {
        val st = ccid(PC_TO_RDR_SLOT_STATUS, RDR_TO_PC_SLOT_STATUS)
        if (st.iccStatus == 2) return false
        try {
            ccid(PC_TO_RDR_POWER_ON, RDR_TO_PC_DATA_BLOCK)
        } catch (e: ReaderException) {
            if (e.code == "no_card") return false
            throw e
        }
        return true
    }

    private fun transmit(apdu: ByteArray): ByteArray {
        if (!useEscape) {
            try {
                return ccid(PC_TO_RDR_XFR_BLOCK, RDR_TO_PC_DATA_BLOCK, apdu).data
            } catch (e: ReaderException) {
                if (e.code != "ccid_failed") throw e
                // Fall through and try the Escape transport once.
                try {
                    val r = ccid(PC_TO_RDR_ESCAPE, RDR_TO_PC_ESCAPE, apdu).data
                    useEscape = true
                    return r
                } catch (_: Exception) {
                    throw e
                }
            }
        }
        return ccid(PC_TO_RDR_ESCAPE, RDR_TO_PC_ESCAPE, apdu).data
    }

    private fun sw(resp: ByteArray): String =
        if (resp.size < 2) "none"
        else "%02X%02X".format(resp[resp.size - 2].toInt() and 0xFF, resp[resp.size - 1].toInt() and 0xFF)

    private fun checkOk(resp: ByteArray, message: String) {
        if (resp.size < 2 || resp[resp.size - 2] != 0x90.toByte() || resp[resp.size - 1] != 0.toByte()) {
            throw ReaderException("apdu_failed", "$message (status ${sw(resp)})")
        }
    }

    private fun authenticate(block: Int, key: ByteArray) {
        val load = byteArrayOf(0xFF.toByte(), 0x82.toByte(), 0, 0, 6) + key
        checkOk(transmit(load), "Load key failed")
        val auth = byteArrayOf(
            0xFF.toByte(), 0x86.toByte(), 0, 0, 5, 1, 0, block.toByte(), 0x60, 0
        )
        checkOk(
            transmit(auth),
            "Card authentication failed. Wrong key or the card is not a MIFARE Classic"
        )
    }

    fun dispose() {
        try { context.unregisterReceiver(permissionReceiver) } catch (_: Exception) {}
        close()
        io.shutdown()
    }
}
