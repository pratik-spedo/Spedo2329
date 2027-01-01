package com.spedo.ai

import android.Manifest
import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothHidDevice
import android.bluetooth.BluetoothHidDeviceAppSdpSettings
import android.bluetooth.BluetoothProfile
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executor
import java.util.concurrent.Executors

/** Built-in Android Bluetooth HID keyboard and consumer-control remote. */
class SpedoTvHidRemote(
    private val activity: Activity,
    private val channel: MethodChannel,
) {
    companion object {
        private const val TAG = "SpedoTvHidRemote"
        private const val PREFS = "spedo_tv_remote"
        private const val LAST_ADDRESS = "last_device_address"
        private const val REQUEST_PERMISSIONS = 7421
        private const val REQUEST_DISCOVERABLE = 7422
        private const val DISCOVERABLE_SECONDS = 180

        private val DESCRIPTOR = byteArrayOf(
            // Report ID 1: boot-compatible 8-byte keyboard input report.
            0x05, 0x01, 0x09, 0x06, 0xA1.toByte(), 0x01,
            0x85.toByte(), 0x01, 0x05, 0x07, 0x19, 0xE0.toByte(), 0x29, 0xE7.toByte(),
            0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95.toByte(), 0x08,
            0x81.toByte(), 0x02, 0x95.toByte(), 0x01, 0x75, 0x08, 0x81.toByte(), 0x01,
            0x95.toByte(), 0x06, 0x75, 0x08, 0x15, 0x00, 0x25, 0x65, 0x05, 0x07,
            0x19, 0x00, 0x29, 0x65, 0x81.toByte(), 0x00, 0xC0.toByte(),
            // Report ID 2: 16-bit Consumer Page usage.
            0x05, 0x0C, 0x09, 0x01, 0xA1.toByte(), 0x01, 0x85.toByte(), 0x02,
            0x15, 0x00, 0x26, 0xFF.toByte(), 0x03, 0x19, 0x00, 0x2A, 0xFF.toByte(), 0x03,
            0x75, 0x10, 0x95.toByte(), 0x01, 0x81.toByte(), 0x00, 0xC0.toByte()
        )

        private val CONSUMER_USAGES = mapOf(
            "volume_up" to 0x00E9,
            "volume_down" to 0x00EA,
            "mute" to 0x00E2,
            "play_pause" to 0x00CD,
            "next" to 0x00B5,
            "previous" to 0x00B6,
            "fast_forward" to 0x00B3,
            "rewind" to 0x00B4,
            "home" to 0x0223,
            "back" to 0x0224,
            "search" to 0x0221,
            "menu" to 0x0040,
            "channel_up" to 0x009C,
            "channel_down" to 0x009D,
            "power" to 0x0030,
            "sleep" to 0x0030,
        )
    }

    private val prefs: SharedPreferences =
        activity.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val executor = Executor { command -> main.post(command) }
    private var adapter: BluetoothAdapter? = BluetoothAdapter.getDefaultAdapter()
    private var hid: BluetoothHidDevice? = null
    private var connectedDevice: BluetoothDevice? = null
    private var pendingConnect: BluetoothDevice? = null
    private var status = "disconnected"
    private var registered = false
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingDiscoverableResult: MethodChannel.Result? = null

    private val profileListener = object : BluetoothProfile.ServiceListener {
        override fun onServiceConnected(profile: Int, proxy: BluetoothProfile) {
            if (profile != BluetoothProfile.HID_DEVICE) return
            hid = proxy as BluetoothHidDevice
            registerApp()
        }

        override fun onServiceDisconnected(profile: Int) {
            if (profile == BluetoothProfile.HID_DEVICE) {
                hid = null
                registered = false
                connectedDevice = null
                setStatus("disconnected", null)
            }
        }
    }

    private val callback = object : BluetoothHidDevice.Callback() {
        override fun onAppStatusChanged(device: BluetoothDevice?, plugged: Boolean) {
            registered = plugged
            if (plugged) {
                val discoverable = pendingDiscoverableResult
                pendingDiscoverableResult = null
                if (discoverable != null) launchDiscoverability(discoverable)
                val target = pendingConnect
                    ?: prefs.getString(LAST_ADDRESS, null)?.let(::getRemoteDeviceSafely)
                if (target != null) connect(target)
            } else {
                pendingDiscoverableResult?.error(
                    "HID_REGISTRATION",
                    "Android did not register the Spedo keyboard remote.",
                    null
                )
                pendingDiscoverableResult = null
                connectedDevice = null
                setStatus("disconnected", null)
            }
        }

        override fun onGetReport(
            device: BluetoothDevice,
            type: Byte,
            id: Byte,
            bufferSize: Int
        ) {
            val report = when (id.toInt() and 0xFF) {
                1 -> ByteArray(8)
                2 -> byteArrayOf(0, 0)
                else -> {
                    try {
                        hid?.reportError(device, BluetoothHidDevice.ERROR_RSP_INVALID_RPT_ID)
                    } catch (error: SecurityException) {
                        Log.w(TAG, "Unable to reject unknown HID report", error)
                    }
                    return
                }
            }
            try {
                hid?.replyReport(device, type, id, report.copyOf(minOf(report.size, bufferSize)))
            } catch (error: SecurityException) {
                Log.w(TAG, "Unable to reply to HID GET_REPORT", error)
            }
        }

        override fun onSetReport(
            device: BluetoothDevice,
            type: Byte,
            id: Byte,
            data: ByteArray
        ) {
            try {
                hid?.reportError(device, BluetoothHidDevice.ERROR_RSP_SUCCESS)
            } catch (error: SecurityException) {
                Log.w(TAG, "Unable to acknowledge HID SET_REPORT", error)
            }
        }

        override fun onConnectionStateChanged(device: BluetoothDevice?, state: Int) {
            if (device == null) return
            when (state) {
                BluetoothProfile.STATE_CONNECTED -> {
                    connectedDevice = device
                    pendingConnect = null
                    if (hasConnectPermission()) {
                        prefs.edit().putString(LAST_ADDRESS, device.address).apply()
                    }
                    setStatus("connected", device)
                }
                BluetoothProfile.STATE_CONNECTING -> setStatus("connecting", device)
                BluetoothProfile.STATE_DISCONNECTED -> {
                    if (connectedDevice?.address == device.address) connectedDevice = null
                    setStatus("disconnected", null)
                }
            }
        }
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "checkSupportAndPermissions" -> result.success(supportState())
            "requestBluetoothPermissions" -> requestPermissions(result)
            "startHidService" -> startHidService(result)
            "stopHidService" -> stopHidService(result)
            "makeDiscoverable" -> makeDiscoverable(result)
            "getBondedDevices" -> getBondedDevices(result)
            "connectDevice" -> connectDevice(call.argument<String>("address"), result)
            "disconnectDevice" -> disconnectDevice(result)
            "sendKey" -> {
                val action = call.argument<String>("action") ?: ""
                val repeat = call.argument<Int>("repeat") ?: 1
                worker.execute { sendRepeated(action, repeat, result) }
            }
            "typeText" -> {
                val text = call.argument<String>("text") ?: ""
                val submit = call.argument<Boolean>("submitEnter") ?: false
                worker.execute { typeText(text, submit, result) }
            }
            "sendSequence" -> {
                val steps = call.argument<List<Map<String, Any?>>>("steps") ?: emptyList()
                worker.execute { sendSequence(steps, result) }
            }
            "reconnectLastDevice" -> {
                val address = prefs.getString(LAST_ADDRESS, null)
                connectDevice(address, result)
            }
            else -> result.notImplemented()
        }
    }

    private fun supportState(): Map<String, Any> {
        val supported = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && adapter != null
        return mapOf(
            "supported" to supported,
            "androidVersionSupported" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P),
            "permissionsGranted" to hasRequiredPermissions(),
            "status" to status,
            "deviceName" to (connectedDevice?.name ?: ""),
            "deviceAddress" to (connectedDevice?.address ?: "")
        )
    }

    private fun requiredPermissions(): Array<String> = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        arrayOf(
            Manifest.permission.BLUETOOTH_CONNECT,
            Manifest.permission.BLUETOOTH_ADVERTISE,
            Manifest.permission.BLUETOOTH_SCAN
        )
    } else emptyArray()

    private fun hasRequiredPermissions(): Boolean = requiredPermissions().all {
        activity.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
    }

    private fun hasConnectPermission(): Boolean = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
        ContextCompat.checkSelfPermission(activity, Manifest.permission.BLUETOOTH_CONNECT) ==
        PackageManager.PERMISSION_GRANTED

    private fun requestPermissions(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            result.success(mapOf("granted" to false, "supported" to false))
            return
        }
        if (hasRequiredPermissions()) {
            result.success(mapOf("granted" to true, "supported" to true))
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            pendingPermissionResult = result
            activity.requestPermissions(requiredPermissions(), REQUEST_PERMISSIONS)
        } else {
            result.success(mapOf("granted" to true, "supported" to true))
        }
    }

    fun onRequestPermissionsResult(requestCode: Int) {
        if (requestCode != REQUEST_PERMISSIONS) return
        val granted = hasRequiredPermissions()
        pendingPermissionResult?.success(mapOf("granted" to granted, "supported" to true))
        pendingPermissionResult = null
    }

    private fun startHidService(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P || adapter == null) {
            result.error("UNSUPPORTED", "Bluetooth HID Device requires Android 9 or newer and Bluetooth hardware.", null)
            return
        }
        if (!hasRequiredPermissions()) {
            result.error("PERMISSION", "Grant Nearby Devices permissions before starting the TV remote.", null)
            return
        }
        if (hid != null) {
            if (!registered) registerApp()
            result.success(true)
            return
        }
        val ok = adapter?.getProfileProxy(activity, profileListener, BluetoothProfile.HID_DEVICE) ?: false
        if (!ok) result.error("HID_UNAVAILABLE", "Android could not open the Bluetooth HID Device profile.", null)
        else result.success(true)
    }

    private fun registerApp() {
        val proxy = hid ?: return
        try {
            val settings = BluetoothHidDeviceAppSdpSettings(
                "Spedo Keyboard Remote",
                "Spedo Universal Smart TV Remote",
                "Spedo AI",
                BluetoothHidDevice.SUBCLASS1_KEYBOARD,
                DESCRIPTOR
            )
            proxy.registerApp(settings, null, null, executor, callback)
        } catch (error: SecurityException) {
            Log.e(TAG, "HID app registration permission denied", error)
            setStatus("disconnected", null)
        }
    }

    private fun stopHidService(result: MethodChannel.Result) {
        try {
            hid?.unregisterApp()
            hid?.let { adapter?.closeProfileProxy(BluetoothProfile.HID_DEVICE, it) }
        } catch (error: Exception) {
            Log.w(TAG, "Unable to close HID profile cleanly", error)
        }
        hid = null
        registered = false
        pendingConnect = null
        connectedDevice = null
        setStatus("disconnected", null)
        result.success(true)
    }

    private fun makeDiscoverable(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P || adapter == null) {
            result.error("UNSUPPORTED", "Bluetooth HID Device requires Android 9 or newer.", null)
            return
        }
        if (!hasRequiredPermissions()) {
            result.error("PERMISSION", "Grant Nearby Devices permissions first.", null)
            return
        }
        if (!registered) {
            if (pendingDiscoverableResult != null) {
                result.error("HID_BUSY", "Bluetooth HID registration is still in progress.", null)
                return
            }
            pendingDiscoverableResult = result
            if (hid == null) {
                val opened = adapter?.getProfileProxy(
                    activity,
                    profileListener,
                    BluetoothProfile.HID_DEVICE
                ) ?: false
                if (!opened) {
                    pendingDiscoverableResult = null
                    result.error("HID_UNAVAILABLE", "Android could not open the Bluetooth HID Device profile.", null)
                }
            } else {
                registerApp()
            }
            return
        }
        launchDiscoverability(result)
    }

    private fun launchDiscoverability(result: MethodChannel.Result) {
        if (!hasRequiredPermissions()) {
            result.error("PERMISSION", "Grant Nearby Devices permissions first.", null)
            return
        }
        val intent = Intent(BluetoothAdapter.ACTION_REQUEST_DISCOVERABLE)
            .putExtra(BluetoothAdapter.EXTRA_DISCOVERABLE_DURATION, DISCOVERABLE_SECONDS)
        activity.startActivityForResult(intent, REQUEST_DISCOVERABLE)
        result.success(true)
    }

    private fun getBondedDevices(result: MethodChannel.Result) {
        if (!hasConnectPermission()) {
            result.error("PERMISSION", "Grant Nearby Devices permission to list paired devices.", null)
            return
        }
        try {
            val devices = adapter?.bondedDevices.orEmpty().map { device ->
                mapOf("name" to (device.name ?: "Bluetooth device"), "address" to device.address)
            }
            result.success(devices)
        } catch (error: SecurityException) {
            result.error("PERMISSION", error.message, null)
        }
    }

    private fun connectDevice(address: String?, result: MethodChannel.Result) {
        if (address.isNullOrBlank()) {
            result.error("ADDRESS", "Choose a paired TV or set-top box first.", null)
            return
        }
        if (!hasConnectPermission()) {
            result.error("PERMISSION", "Grant Nearby Devices permission to connect.", null)
            return
        }
        if (hid == null) {
            pendingConnect = getRemoteDeviceSafely(address)
            startHidService(result)
            return
        }
        val device = getRemoteDeviceSafely(address)
        if (device == null) {
            result.error("ADDRESS", "The Bluetooth address is invalid.", null)
            return
        }
        pendingConnect = device
        setStatus("connecting", device)
        connect(device)
        result.success(true)
    }

    private fun connect(device: BluetoothDevice) {
        val proxy = hid ?: return
        if (!registered) {
            pendingConnect = device
            return
        }
        try {
            setStatus("connecting", device)
            proxy.connect(device)
        } catch (error: SecurityException) {
            Log.e(TAG, "HID connect permission denied", error)
            setStatus("disconnected", null)
        }
    }

    private fun disconnectDevice(result: MethodChannel.Result) {
        try {
            val device = connectedDevice
            if (device != null) hid?.disconnect(device)
            connectedDevice = null
            setStatus("disconnected", null)
            result.success(true)
        } catch (error: SecurityException) {
            result.error("PERMISSION", error.message, null)
        }
    }

    private fun getRemoteDeviceSafely(address: String?): BluetoothDevice? = try {
        if (address.isNullOrBlank()) null else adapter?.getRemoteDevice(address)
    } catch (_: IllegalArgumentException) {
        null
    } catch (_: SecurityException) {
        null
    }

    private fun sendRepeated(action: String, rawRepeat: Int, result: MethodChannel.Result) {
        val repeat = rawRepeat.coerceIn(1, 15)
        try {
            repeat(repeat) { index ->
                sendAction(action)
                if (index < repeat - 1) Thread.sleep(90)
            }
            main.post { result.success(true) }
        } catch (error: Exception) {
            main.post { result.error("SEND_FAILED", error.message, null) }
        }
    }

    private fun sendSequence(steps: List<Map<String, Any?>>, result: MethodChannel.Result) {
        try {
            for (step in steps.take(40)) {
                val action = step["action"]?.toString() ?: continue
                if (action == "type_text") {
                    typeTextNow(
                        step["text"]?.toString().orEmpty(),
                        step["submit"] as? Boolean ?: false
                    )
                } else {
                    val repeat = (step["repeat"] as? Number)?.toInt() ?: 1
                    sendRepeatedNow(action, repeat)
                }
                Thread.sleep(90)
            }
            main.post { result.success(true) }
        } catch (error: Exception) {
            main.post { result.error("SEQUENCE_FAILED", error.message, null) }
        }
    }

    private fun typeText(text: String, submit: Boolean, result: MethodChannel.Result) {
        try {
            typeTextNow(text, submit)
            main.post { result.success(true) }
        } catch (error: Exception) {
            main.post { result.error("TYPE_FAILED", error.message, null) }
        }
    }

    private fun typeTextNow(text: String, submit: Boolean) {
        text.take(512).forEach { char ->
            sendCharacter(char)
            Thread.sleep(35)
        }
        if (submit) {
            sendKeyTap(0x28, 0)
        }
    }

    private fun sendRepeatedNow(action: String, rawRepeat: Int) {
        val count = rawRepeat.coerceIn(1, 15)
        repeat(count) { index ->
            sendAction(action)
            if (index < count - 1) Thread.sleep(90)
        }
    }

    private fun sendAction(action: String) {
        val device = connectedDevice ?: throw IllegalStateException("Connect a TV or set-top box first.")
        val keyboard = mapKeyboardAction(action)
        if (keyboard != null) {
            sendKeyTap(keyboard, if (action == "enter" || action == "ok") 0 else 0)
            return
        }
        val usage = CONSUMER_USAGES[action] ?: throw IllegalArgumentException("Unsupported TV action: $action")
        sendConsumerTap(device, usage)
    }

    private fun mapKeyboardAction(action: String): Int? = when (action) {
        "back" -> 0x29
        "up" -> 0x52
        "down" -> 0x51
        "left" -> 0x50
        "right" -> 0x4F
        "enter", "ok" -> 0x28
        "escape", "backspace", "tab" -> when (action) {
            "escape" -> 0x29
            "backspace" -> 0x2A
            else -> 0x2B
        }
        else -> null
    }

    private fun sendKeyTap(keyCode: Int, modifier: Int) {
        val device = connectedDevice ?: throw IllegalStateException("Connect a TV or set-top box first.")
        sendKeyboardReport(device, modifier, keyCode)
        Thread.sleep(40)
        sendKeyboardReport(device, 0, 0)
    }

    private fun sendCharacter(char: Char) {
        val mapping = asciiKey(char) ?: return
        sendKeyTap(mapping.first, mapping.second)
    }

    private fun asciiKey(char: Char): Pair<Int, Int>? {
        if (char in 'a'..'z') return (0x04 + char.code - 'a'.code) to 0
        if (char in 'A'..'Z') return (0x04 + char.code - 'A'.code) to 0x02
        if (char in '1'..'9') return (0x1E + char.code - '1'.code) to 0
        if (char == '0') return 0x27 to 0
        return when (char) {
            ' ' -> 0x2C to 0
            '-' -> 0x2D to 0
            '_' -> 0x2D to 0x02
            '=' -> 0x2E to 0
            '+' -> 0x2E to 0x02
            '[' -> 0x2F to 0
            '{' -> 0x2F to 0x02
            ']' -> 0x30 to 0
            '}' -> 0x30 to 0x02
            '\\' -> 0x31 to 0
            '|' -> 0x31 to 0x02
            ';' -> 0x33 to 0
            ':' -> 0x33 to 0x02
            '\'' -> 0x34 to 0
            '"' -> 0x34 to 0x02
            '`' -> 0x35 to 0
            '~' -> 0x35 to 0x02
            ',' -> 0x36 to 0
            '<' -> 0x36 to 0x02
            '.' -> 0x37 to 0
            '>' -> 0x37 to 0x02
            '/' -> 0x38 to 0
            '?' -> 0x38 to 0x02
            '!' -> 0x1E to 0x02
            '@' -> 0x1F to 0x02
            '#' -> 0x20 to 0x02
            '$' -> 0x21 to 0x02
            '%' -> 0x22 to 0x02
            '^' -> 0x23 to 0x02
            '&' -> 0x24 to 0x02
            '*' -> 0x25 to 0x02
            '(' -> 0x26 to 0x02
            ')' -> 0x27 to 0x02
            else -> null
        }
    }

    private fun sendKeyboardReport(device: BluetoothDevice, modifier: Int, keyCode: Int) {
        val bytes = byteArrayOf(modifier.toByte(), 0, keyCode.toByte(), 0, 0, 0, 0, 0)
        if (hid?.sendReport(device, 1, bytes) != true) {
            throw IllegalStateException("Bluetooth HID keyboard report failed.")
        }
    }

    private fun sendConsumerTap(device: BluetoothDevice, usage: Int) {
        val bytes = byteArrayOf((usage and 0xFF).toByte(), ((usage shr 8) and 0xFF).toByte())
        if (hid?.sendReport(device, 2, bytes) != true) {
            throw IllegalStateException("Bluetooth HID consumer report failed.")
        }
        Thread.sleep(40)
        if (hid?.sendReport(device, 2, byteArrayOf(0, 0)) != true) {
            throw IllegalStateException("Bluetooth HID consumer release failed.")
        }
    }

    fun dispose() {
        pendingPermissionResult?.error("CANCELLED", "Activity closed before permission response.", null)
        pendingPermissionResult = null
        pendingDiscoverableResult?.error("CANCELLED", "Activity closed before discoverability started.", null)
        pendingDiscoverableResult = null
        try {
            hid?.unregisterApp()
            hid?.let { adapter?.closeProfileProxy(BluetoothProfile.HID_DEVICE, it) }
        } catch (error: Exception) {
            Log.w(TAG, "Unable to close HID profile during activity disposal", error)
        }
        hid = null
        worker.shutdownNow()
    }

    private fun setStatus(next: String, device: BluetoothDevice?) {
        status = next
        val payload = mapOf(
            "status" to next,
            "deviceName" to (device?.let { safeName(it) } ?: ""),
            "deviceAddress" to (device?.address ?: "")
        )
        main.post { channel.invokeMethod("onConnectionStateChanged", payload) }
    }

    private fun safeName(device: BluetoothDevice): String = try {
        if (hasConnectPermission()) device.name ?: "Bluetooth TV" else "Bluetooth TV"
    } catch (_: SecurityException) {
        "Bluetooth TV"
    }
}
