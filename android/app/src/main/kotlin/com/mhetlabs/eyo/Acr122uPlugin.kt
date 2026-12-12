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
import java.text.SimpleDateFormat
import java.util.ArrayDeque
import java.util.Date
import java.util.Locale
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
        private val ANTENNA_ON = byteArrayOf(
            0xFF.toByte(), 0, 0, 0, 4, 0xD4.toByte(), 0x32, 1, 1
        )
    }

    /** [code] is surfaced to Dart as the PlatformException code. */
    private class ReaderException(val code: String, message: String) : Exception(message)

    private val channel = MethodChannel(messenger, CHANNEL)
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

    // In-memory ring buffer shown in the app (Reader test screen).
    private val logLines = ArrayDeque<String>()
    private val timeFmt = SimpleDateFormat("HH:mm:ss.SSS", Locale.US)

    private fun log(line: String) {
        synchronized(logLines) {
            logLines.addLast("${timeFmt.format(Date())} $line")
            while (logLines.size > 600) logLines.removeFirst()
        }
        android.util.Log.d("EyoAcr122u", line)
    }

    private fun hex(b: ByteArray, len: Int = b.size): String =
        (0 until len).joinToString(" ") { "%02X".format(b[it].toInt() and 0xFF) }

    /** Hex for the log. The MIFARE key in Load Authentication Keys (FF 82) is masked. */
    private fun hexForLog(payload: ByteArray): String =
        if (payload.size >= 11 && payload[0] == 0xFF.toByte() && payload[1] == 0x82.toByte()) {
            hex(payload, 5) + " <key hidden>"
        } else hex(payload)

    private val permissionReceiver = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context, intent: Intent) {
            if (intent.action != ACTION_PERMISSION) return
            val granted = intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false)
            log("USB permission result: ${if (granted) "granted" else "denied"}")
            pendingPermission?.success(granted)
            pendingPermission = null
        }
    }

    private val usbEventReceiver = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context, intent: Intent) {
            val dev: UsbDevice? = if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableExtra(UsbManager.EXTRA_DEVICE, UsbDevice::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(UsbManager.EXTRA_DEVICE)
            }
            if (dev != null && !(dev.vendorId == VENDOR_ID && dev.productId == PRODUCT_ID)) return
            when (intent.action) {
                UsbManager.ACTION_USB_DEVICE_ATTACHED -> notifyAttached()
                UsbManager.ACTION_USB_DEVICE_DETACHED -> {
                    log("USB device detached")
                    // Drop the handle on the IO thread so an in-flight transfer is not raced.
                    io.execute { close() }
                    main.post { channel.invokeMethod("usbDetached", null) }
                }
            }
        }
    }

    init {
        channel.setMethodCallHandler(this)
        val filter = IntentFilter(ACTION_PERMISSION)
        val usbFilter = IntentFilter().apply {
            addAction(UsbManager.ACTION_USB_DEVICE_ATTACHED)
            addAction(UsbManager.ACTION_USB_DEVICE_DETACHED)
        }
        if (Build.VERSION.SDK_INT >= 33) {
            context.registerReceiver(permissionReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            // These are protected system broadcasts, only the system can send them.
            context.registerReceiver(usbEventReceiver, usbFilter, Context.RECEIVER_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            context.registerReceiver(permissionReceiver, filter)
            @Suppress("UnspecifiedRegisterReceiverFlag")
            context.registerReceiver(usbEventReceiver, usbFilter)
        }
    }

    /** Tells Dart a reader is plugged in. Also called by MainActivity for the launch intent. */
    fun notifyAttached() {
        log("USB device attached")
        main.post { channel.invokeMethod("usbAttached", null) }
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
            "getLog" -> result.success(synchronized(logLines) { logLines.joinToString("\n") })
            "clearLog" -> {
                synchronized(logLines) { logLines.clear() }
                result.success(true)
            }
            "diagnose" -> async(result) { diagnose() }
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
            log("requestPermission: ACR122U (072F:2200) not found")
            result.error("no_reader", "ACR122U not connected", null)
            return
        }
        if (usb.hasPermission(device)) {
            result.success(true)
            return
        }
        log("requestPermission: asking Android for USB permission")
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
                val msg = e.message ?: e.javaClass.simpleName
                log("ERROR [$code] $msg")
                main.post { result.error(code, msg, null) }
            }
        }
    }

    @Synchronized
    private fun open() {
        if (connection != null) return
        val device = findDevice()
            ?: throw ReaderException("no_reader", "ACR122U not connected")
        if (!usb.hasPermission(device)) {
            throw ReaderException("no_permission", "USB permission not granted for the ACR122U")
        }
        log("open: ${device.deviceName} interfaces=${device.interfaceCount}")
        var chosen: UsbInterface? = null
        var inEp: UsbEndpoint? = null
        var outEp: UsbEndpoint? = null
        for (i in 0 until device.interfaceCount) {
            val itf = device.getInterface(i)
            log("  interface #${itf.id} class=0x%02X sub=0x%02X endpoints=${itf.endpointCount}"
                .format(itf.interfaceClass, itf.interfaceSubclass))
            var bi: UsbEndpoint? = null
            var bo: UsbEndpoint? = null
            for (e in 0 until itf.endpointCount) {
                val ep = itf.getEndpoint(e)
                log("    endpoint 0x%02X type=${ep.type} dir=${if (ep.direction == UsbConstants.USB_DIR_IN) "IN" else "OUT"} maxPacket=${ep.maxPacketSize}"
                    .format(ep.address))
                if (ep.type == UsbConstants.USB_ENDPOINT_XFER_BULK) {
                    if (ep.direction == UsbConstants.USB_DIR_IN) bi = ep else bo = ep
                }
            }
            // Prefer the smart card (CCID, class 0x0B) interface.
            if (bi != null && bo != null && (chosen == null || itf.interfaceClass == 0x0B)) {
                chosen = itf; inEp = bi; outEp = bo
            }
        }
        if (chosen == null) {
            throw ReaderException("no_endpoints", "No bulk in/out endpoints on the reader")
        }
        val conn = usb.openDevice(device)
            ?: throw ReaderException("open_failed", "Android refused to open the reader (openDevice returned null)")
        if (!conn.claimInterface(chosen, true)) {
            log("claimInterface #${chosen.id}: FAILED")
            conn.close()
            throw ReaderException("claim_failed", "Cannot claim reader interface #${chosen.id} (in use by another app?)")
        }
        log("claimInterface #${chosen.id}: ok")
        connection = conn; iface = chosen; bulkIn = inEp; bulkOut = outEp
        drainStale(conn, inEp!!)
        initializeReader()
    }

    /** Discards any response left over from an earlier session so sequences stay in step. */
    private fun drainStale(conn: UsbDeviceConnection, ep: UsbEndpoint) {
        val buf = ByteArray(512)
        var drained = 0
        while (drained < 8) {
            val n = conn.bulkTransfer(ep, buf, buf.size, 50)
            if (n <= 0) break
            log("drained stale data: ${hex(buf, n)}")
            drained++
        }
    }

    /**
     * Reader start-up: firmware, PICC parameter, RF antenna on, brief green LED flash.
     * Per API-ACR122U-2.04 section 7 the reader polls for tags on its own, but the antenna
     * can be switched off, so it is switched on explicitly. Failures are warnings only.
     */
    private fun initializeReader() {
        run {
            fun step(name: String, apdu: ByteArray) {
                try {
                    val r = exchange(PC_TO_RDR_ESCAPE, RDR_TO_PC_ESCAPE, apdu).data
                    log("init $name: ${hex(r)}")
                } catch (e: Exception) {
                    log("WARN init $name failed: ${e.message}")
                }
            }
            step("firmware", byteArrayOf(0xFF.toByte(), 0, 0x48, 0, 0))
            step("picc-parameter", byteArrayOf(0xFF.toByte(), 0, 0x50, 0, 0))
            step("antenna-on", ANTENNA_ON)
            step("led-green", ledCommand(0x0E))
            try { Thread.sleep(250) } catch (_: InterruptedException) {}
            step("led-idle", ledCommand(0x0D))
        }
    }

    /** FF 00 40 <state> 04 T1 T2 repeat buzzer (manual section 6.2). */
    private fun ledCommand(state: Int) =
        byteArrayOf(0xFF.toByte(), 0, 0x40, state.toByte(), 4, 0, 0, 0, 0)

    @Synchronized
    private fun close() {
        try { iface?.let { connection?.releaseInterface(it) } } catch (_: Exception) {}
        try { connection?.close() } catch (_: Exception) {}
        if (connection != null) log("closed reader connection")
        connection = null; iface = null; bulkIn = null; bulkOut = null
        useEscape = false
    }

    private class CcidResponse(val iccStatus: Int, val data: ByteArray)

    /** Opens the reader if needed, then one CCID round trip. Any failure other than no_card resets it. */
    @Synchronized
    private fun ccid(msgType: Int, respType: Int, payload: ByteArray = ByteArray(0)): CcidResponse {
        try {
            open()
            return exchange(msgType, respType, payload)
        } catch (e: ReaderException) {
            // A missing card is a normal outcome, keep the connection. Anything else resets it.
            if (e.code != "no_card") close()
            throw e
        } catch (e: Exception) {
            close()
            throw e
        }
    }

    /** One CCID request/response round trip on slot 0 over the open connection. */
    private fun exchange(msgType: Int, respType: Int, payload: ByteArray): CcidResponse {
        val conn = connection ?: throw ReaderException("not_open", "Reader is not open")
        val msg = ByteArray(10 + payload.size)
        msg[0] = msgType.toByte()
        // dwLength, little endian (bytes 1..4). Byte 5 is the slot, byte 6 the sequence.
        msg[1] = (payload.size and 0xFF).toByte()
        msg[2] = ((payload.size shr 8) and 0xFF).toByte()
        val s = (seq++ and 0xFF).toByte()
        msg[6] = s
        System.arraycopy(payload, 0, msg, 10, payload.size)
        log("TX 0x%02X seq=%d: %s".format(msgType, s.toInt() and 0xFF, hex(msg, 10) +
            (if (payload.isEmpty()) "" else " | " + hexForLog(payload))))
        val sent = conn.bulkTransfer(bulkOut, msg, msg.size, TIMEOUT_MS)
        if (sent < 0) throw ReaderException("usb_io", "USB write to the reader failed (bulkTransfer returned $sent)")
        // Large enough for a full CCID message (10 byte header + 271 data) and a whole packet.
        val buf = ByteArray(maxOf(512, bulkIn?.maxPacketSize ?: 0))
        repeat(6) {
            val n = conn.bulkTransfer(bulkIn, buf, buf.size, TIMEOUT_MS)
            if (n < 10) {
                log("RX short or timeout (n=$n)")
                throw ReaderException("usb_io", "USB read from the reader failed or timed out (n=$n)")
            }
            log("RX: ${hex(buf, n)}")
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
    }

    /** Step by step self test. Each map has step, ok, message. */
    private fun diagnose(): List<Map<String, Any>> {
        val out = ArrayList<Map<String, Any>>()
        fun add(step: String, ok: Boolean, msg: String) {
            log("diagnose $step: ${if (ok) "OK" else "FAIL"} $msg")
            out.add(mapOf("step" to step, "ok" to ok, "message" to msg))
        }
        log("--- diagnose start ---")
        val device = findDevice()
        if (device == null) {
            add("device found", false, "No USB device 072F:2200. Check the OTG adapter and cable.")
            return out
        }
        add("device found", true, "${device.productName ?: "ACR122U"} at ${device.deviceName}, ${device.interfaceCount} interface(s)")
        if (!usb.hasPermission(device)) {
            add("permission", false, "USB permission not granted. Use Request USB permission.")
            return out
        }
        add("permission", true, "granted")
        synchronized(this) {
            close() // start from a clean state so open and claim really run
            try {
                open()
                add("open", true, "device opened")
                add("claim interface", true, "interface #${iface?.id} claimed, bulk IN 0x%02X OUT 0x%02X"
                    .format(bulkIn?.address ?: 0, bulkOut?.address ?: 0))
            } catch (e: Exception) {
                val code = (e as? ReaderException)?.code ?: "reader_error"
                add(if (code == "claim_failed") "claim interface" else "open", false, "[$code] ${e.message}")
                close()
                return out
            }
        }
        try {
            val fw = ccid(PC_TO_RDR_ESCAPE, RDR_TO_PC_ESCAPE, byteArrayOf(0xFF.toByte(), 0, 0x48, 0, 0)).data
            add("firmware", true, String(fw, Charsets.US_ASCII).trim())
        } catch (e: Exception) {
            add("firmware", false, e.message ?: "failed")
        }
        try {
            val st = ccid(PC_TO_RDR_SLOT_STATUS, RDR_TO_PC_SLOT_STATUS)
            val text = when (st.iccStatus) {
                0 -> "card present and active"
                1 -> "card present, not powered"
                else -> "no card on the reader"
            }
            add("slot status", true, text)
            if (st.iccStatus == 2) {
                add("power on", true, "skipped, place a card on the reader and run again")
            } else {
                try {
                    val atr = ccid(PC_TO_RDR_POWER_ON, RDR_TO_PC_DATA_BLOCK).data
                    add("power on", true, "ATR ${hex(atr)}")
                } catch (e: Exception) {
                    add("power on", false, e.message ?: "failed")
                }
            }
        } catch (e: Exception) {
            add("slot status", false, e.message ?: "failed")
        }
        try {
            val r = ccid(PC_TO_RDR_ESCAPE, RDR_TO_PC_ESCAPE, ANTENNA_ON).data
            val ok = r.size >= 2 && r[r.size - 2] == 0x90.toByte() && r[r.size - 1] == 0.toByte()
            add("antenna", ok, "RF antenna on command answered ${hex(r)}" + if (ok) "" else " (expected ... 90 00)")
        } catch (e: Exception) {
            add("antenna", false, e.message ?: "failed")
        }
        return out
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
        try { context.unregisterReceiver(usbEventReceiver) } catch (_: Exception) {}
        close()
        io.shutdown()
    }
}
