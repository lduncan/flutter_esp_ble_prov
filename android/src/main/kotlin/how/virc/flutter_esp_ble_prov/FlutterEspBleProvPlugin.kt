package how.virc.flutter_esp_ble_prov

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothDevice
import android.bluetooth.le.ScanResult
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.Nullable
import androidx.core.app.ActivityCompat
import com.espressif.provisioning.*
import com.espressif.provisioning.listeners.BleScanListener
import com.espressif.provisioning.listeners.ProvisionListener
import com.espressif.provisioning.listeners.ResponseListener
import com.espressif.provisioning.listeners.WiFiScanListener
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import io.flutter.plugin.common.PluginRegistry
import org.greenrobot.eventbus.EventBus
import org.greenrobot.eventbus.Subscribe
import org.greenrobot.eventbus.ThreadMode
import java.lang.Exception


/**
 * The data required to be able to connect to an Espressif BLE device.
 *
 * @param device The BLE device from a BLE scan
 * @param scanResult The ScanResult from a BLE scan
 */
class BleConnector(val device: BluetoothDevice, scanResult: ScanResult) {

  /**
   * The service ID used when connecting
   */
  val primaryServiceUuid: String

  init {
    primaryServiceUuid = scanResult.scanRecord?.serviceUuids?.get(0)?.toString() ?: ""
  }
}


/**
 * Combined context from a method channel call from the Flutter side.
 */
class CallContext(val call: MethodCall, val result: Result) {

  /**
   * Extracts an argument's value from the method call, and returns an error condition if it is not
   * present.
   */
  fun arg(name: String): String? {
    val v = call.argument<String>(name)
    if (v == null) {
      result.error("E0", "Missing argument: $name", "The argument $name was not provided")
    }
    return v
  }

  /**
   * The Security 2 username, or "" when not provided (Security 0/1 ignore it).
   */
  fun username(): String = call.argument<String>("username") ?: ""

}


/**
 * Allows for asynchronously requesting permissions based on platform version.
 *
 * The version switch is required because Bluetooth permission requirements changed at S (31).
 */
class PermissionManager(val boss: Boss) : PluginRegistry.RequestPermissionsResultListener {

  lateinit var callback: (Boolean) -> Unit

  val callbacks = mutableMapOf<Int, (Boolean) -> Unit>()
  var lastCallbackId = 0

  /**
   * Required permissions for the current version of the SDK.
   */
  val permissions: Array<String>
    get() {
      // https://developer.android.com/guide/topics/connectivity/bluetooth/permissions
      return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
      } else {
        arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.BLUETOOTH, Manifest.permission.BLUETOOTH_ADMIN)
      }
    }

  /**
   * Check permissions are granted and request them otherwise.
   */
  fun ensure(fCallback: (Boolean) -> Unit) {
    callback = fCallback
    val toRequest: MutableList<String> = mutableListOf()
    for (p in permissions) {
      if (ActivityCompat.checkSelfPermission(boss.platformActivity, p) != PackageManager.PERMISSION_GRANTED) {
        toRequest.add(p)
      }
    }
    if (toRequest.size > 0) {
      ActivityCompat.requestPermissions(boss.platformActivity, toRequest.toTypedArray(), 0)
    } else {
      fCallback(true)
    }
  }

  /**
   * Called on permission request result.
   */
  override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray): Boolean {
    boss.d("permission result")
    if (this::callback.isInitialized) {
      callback(true)
    }
    return true
  }
}


abstract class ActionManager(val boss: Boss) {
  abstract fun call(ctx: CallContext)
}


/**
 * Overall controller for method handling and state.
 *
 * Everything is asynchronous here, and this class handles that stuff through a series of
 * "manager" classes.
 */
class Boss {

  private val logTag = "FlutterEspBleProv"

  // Method names as called from Flutter across the channel.
  private val scanBleMethod = "scanBleDevices"
  private val scanWifiMethod = "scanWifiNetworks"
  private val customConfigureMethod = "customConfigure"
  private val provisionWifiMethod = "provisionWifi"
  private val openSessionMethod = "openSession"
  private val sendSessionDataMethod = "sendSessionData"
  private val closeSessionMethod = "closeSession"
  private val platformVersionMethod = "getPlatformVersion"

  /**
   * The available scanned BLE devices.
   */
  val devices = mutableMapOf<String, BleConnector>()

  /**
   * The available WiFi networks for the most recently scanned BLE device.
   */
  val networks = mutableSetOf<String>()

  // Managers performing the various actions
  private val permissionManager: PermissionManager = PermissionManager(this)
  private val bleScanner: BleScanManager = BleScanManager(this)
  private val wifiScanner: WifiScanManager = WifiScanManager(this)
  private val customConfigurer: CustomConfigurationManager = CustomConfigurationManager(this)
  private val wifiProvisioner: WifiProvisionManager = WifiProvisionManager(this)
  private val sessionManager: SessionManager = SessionManager(this)

  /**
   * Sink for session events to Flutter, while it's listening.
   */
  var sessionEvents: EventChannel.EventSink? = null

  private lateinit var platformContext: Context
  lateinit var platformActivity: Activity

  val espManager: ESPProvisionManager get() = ESPProvisionManager.getInstance(platformContext)

  // Logging shortcuts
  fun d(msg: String) = Log.d(logTag, msg)
  fun e(msg: String) = Log.e(logTag, msg)
  fun i(msg: String) = Log.i(logTag, msg)

  fun connector(deviceName: String): BleConnector? {
    return devices[deviceName]
  }

  /**
   * Connect to a named device with proofOfPossession string, and once connected, execute the
   * callback.
   *
   * The SDK replaces the security type with the device's sec_ver (and Security 2 patch version)
   * from proto-ver when the session starts; SECURITY_2 here only applies to devices that report
   * neither, and then falls back to SECURITY_1.
   */
  fun connect(conn: BleConnector, proofOfPossession: String, username: String, onConnectCallback: (ESPDevice) -> Unit) {
    // Connection events don't say which device they're for, so an open session would take this
    // connection's disconnect as its own.
    sessionManager.closeAll(notify = true)
    val esp = espManager.createESPDevice(ESPConstants.TransportType.TRANSPORT_BLE, ESPConstants.SecurityType.SECURITY_2)
    EventBus.getDefault().register(object {
      @Subscribe(threadMode = ThreadMode.MAIN)
      fun onEvent(event: DeviceConnectionEvent) {
        d("bus event $event ${event.eventType}")
        when (event.eventType) {
          ESPConstants.EVENT_DEVICE_CONNECTED -> {
            EventBus.getDefault().unregister(this)
            esp.proofOfPossession = proofOfPossession
            esp.userName = username
            onConnectCallback(esp)
          }
        }
      }
    })
    esp.connectBLEDevice(conn.device, conn.primaryServiceUuid)
  }

  fun call(call: MethodCall, result: Result) {
    permissionManager.ensure(fun(_: Boolean) {
      val ctx = CallContext(call, result)
      when (call.method) {
        platformVersionMethod -> getPlatformVersion(ctx)
        scanBleMethod -> bleScanner.call(ctx)
        customConfigureMethod -> customConfigurer.call(ctx)
        scanWifiMethod -> wifiScanner.call(ctx)
        provisionWifiMethod -> wifiProvisioner.call(ctx)
        openSessionMethod -> sessionManager.open(ctx)
        sendSessionDataMethod -> sessionManager.send(ctx)
        closeSessionMethod -> sessionManager.close(ctx)
        else -> result.notImplemented()
      }
    })
  }

  private fun getPlatformVersion(ctx: CallContext) {
    ctx.result.success("Android ${Build.VERSION.RELEASE}")
  }

  fun attachActivity(activity: Activity) {
    platformActivity = activity
  }

  fun attachContext(context: Context) {
    platformContext = context
  }

  fun attachBinding(binding: ActivityPluginBinding) {
    binding.addRequestPermissionsResultListener(permissionManager)
  }

  fun detachBinding(binding: ActivityPluginBinding) {
    binding.removeRequestPermissionsResultListener(permissionManager)
  }
}


class BleScanManager(boss: Boss) : ActionManager(boss) {

  @SuppressLint("MissingPermission")
  override fun call(ctx: CallContext) {
    boss.d("searchBleEspDevices: start")
    val prefix = ctx.arg("prefix") ?: return

    // The library scans for a fixed time. When asked for one device by its
    // full name (a control session), stop as soon as it's seen; stopping
    // reports scanCompleted, so the result is sent once only.
    var stopped = false
    var answered = false

    boss.espManager.searchBleEspDevices(prefix, object : BleScanListener {
      override fun scanStartFailed() {
        // TODO("Not yet implemented")
        // Check bluetooth is enabled on device.
        boss.e("scanStartFailed")
        ctx.result.error("20","scanStartFailed", null)
      }

      override fun onPeripheralFound(device: BluetoothDevice?, scanResult: ScanResult?) {
        device ?: return
        scanResult ?: return
        boss.devices.put(device.name, BleConnector(device, scanResult))
        if (!stopped && device.name == prefix) {
          stopped = true
          boss.espManager.stopBleScan()
        }
      }

      override fun scanCompleted() {
        if (answered) return
        answered = true
        ctx.result.success(ArrayList<String>(boss.devices.keys))
        boss.d("searchBleEspDevices: scanComplete")
      }

      override fun onFailure(e: java.lang.Exception?) {
        //TODO("Not yet implemented")
        boss.e("scan onFailure")
        ctx.result.error("21",e?.localizedMessage, null)
      }

    })
  }

}

class WifiScanManager(boss: Boss) : ActionManager(boss) {
  override fun call(ctx: CallContext) {
    val name = ctx.arg("deviceName") ?: return
    val proofOfPossession = ctx.arg("proofOfPossession") ?: return
    val conn = boss.connector(name) ?: return
    boss.d("esp connect: start")
    boss.connect(conn, proofOfPossession, ctx.username()) { esp ->
      boss.d("scanNetworks: start")
      esp.scanNetworks(object : WiFiScanListener {
        override fun onWifiListReceived(wifiList: ArrayList<WiFiAccessPoint>?) {
          wifiList ?: return
          wifiList.forEach { boss.networks.add(it.wifiName) }
          boss.d("scanNetworks: complete ${boss.networks}")
          Handler(Looper.getMainLooper()).post {
            ctx.result.success(ArrayList<String>(boss.networks))
          }
          boss.d("scanNetworks: complete 2 ${boss.networks}")
          esp.disconnectDevice()
        }

        override fun onWiFiScanFailed(e: java.lang.Exception?) {
          boss.e("scanNetworks: error $e")
          ctx.result.error("E1", "WiFi scan failed", "Exception details $e")
        }
      })
    }
  }
}

class CustomConfigurationManager(boss: Boss) : ActionManager(boss) {
  override fun call(ctx: CallContext) {
    boss.e("customConfigure ${ctx.call.arguments}")
    val path = ctx.arg("path") ?: return
    val data = ctx.arg("data") ?: return
    val deviceName = ctx.arg("deviceName") ?: return
    val proofOfPossession = ctx.arg("proofOfPossession") ?: return
    val conn = boss.connector(deviceName) ?: return

    boss.connect(conn, proofOfPossession, ctx.username()) { esp ->
      boss.d("configure: start")
      esp.sendDataToCustomEndPoint(path, data.toByteArray(Charsets.UTF_8), object : ResponseListener {
        override fun onSuccess(returnData: ByteArray?) {
          //TODO("Not yet implemented")
          if (returnData != null) {
            val stringResponse = String(returnData, Charsets.UTF_8)
            boss.d(stringResponse)
            ctx.result.success(stringResponse)
          } else {
            ctx.result.error("20", "error", null)
          }
          esp.disconnectDevice()
        }

        override fun onFailure(e: Exception?) {
          //boss.e(e.localizedMessage)
          //TODO("Not yet implemented")
          ctx.result.error("", "error: Failed to configure device. path: ${path}, data: ${data} ", null)
          esp.disconnectDevice()
        }
      })
    }
  }

}

class WifiProvisionManager(boss: Boss) : ActionManager(boss) {
  override fun call(ctx: CallContext) {
    boss.e("provisionWifi ${ctx.call.arguments}")
    val ssid = ctx.arg("ssid") ?: return
    val passphrase = ctx.arg("passphrase") ?: return
    val deviceName = ctx.arg("deviceName") ?: return
    val proofOfPossession = ctx.arg("proofOfPossession") ?: return
    val conn = boss.connector(deviceName) ?: return

    boss.connect(conn, proofOfPossession, ctx.username()) { esp ->
      boss.d("provision: start")
      esp.provision(ssid, passphrase, object : ProvisionListener {
        override fun createSessionFailed(e: java.lang.Exception?) {
          boss.e("wifiprovision createSessionFailed")
        }

        override fun wifiConfigSent() {
          boss.d("wifiConfigSent")
        }

        override fun wifiConfigFailed(e: java.lang.Exception?) {
          boss.e("wifiConfiFailed $e")
          ctx.result.success(false)
        }

        override fun wifiConfigApplied() {
          boss.d("wifiConfigApplied")
        }

        override fun wifiConfigApplyFailed(e: java.lang.Exception?) {
          boss.e("wifiConfigApplyFailed $e")
          ctx.result.success(false)
        }

        override fun provisioningFailedFromDevice(failureReason: ESPConstants.ProvisionFailureReason?) {
          boss.e("provisioningFailedFromDevice $failureReason")
          ctx.result.success(false)
        }

        override fun deviceProvisioningSuccess() {
          boss.d("deviceProvisioningSuccess")
          ctx.result.success(true)
        }

        override fun onProvisioningFailed(e: java.lang.Exception?) {
          boss.e("onProvisioningFailed")
          ctx.result.success(false)
        }

      })
    }
  }

}


/**
 * A long-lived session with a provisioned device (e.g. its control service), so a run of requests
 * pays for the BLE connection and Security 2 handshake once rather than per request.
 *
 * DeviceConnectionEvents don't identify their device, so only one session is open at a time and a
 * disconnect is taken to be its own. Results are posted to the main thread, and [sessions] is only
 * touched there.
 */
class SessionManager(val boss: Boss) {

  private val sessions = mutableMapOf<String, ESPDevice>()
  private var subscriber: Any? = null
  private val main = Handler(Looper.getMainLooper())

  private fun subscribe(s: Any) {
    unsubscribe()
    subscriber = s
    EventBus.getDefault().register(s)
  }

  private fun unsubscribe() {
    subscriber?.let { EventBus.getDefault().unregister(it) }
    subscriber = null
  }

  fun open(ctx: CallContext) {
    val name = ctx.arg("deviceName") ?: return
    val proofOfPossession = ctx.arg("proofOfPossession") ?: return
    if (sessions.containsKey(name)) {
      ctx.result.success(null)
      return
    }
    closeAll()
    val conn = boss.connector(name)
    if (conn == null) {
      ctx.result.error("DEVICE_NOT_FOUND", "$name has not been found by a scan", null)
      return
    }

    val esp = boss.espManager.createESPDevice(ESPConstants.TransportType.TRANSPORT_BLE, ESPConstants.SecurityType.SECURITY_2)
    var pending = true

    fun fail(code: String, message: String) {
      if (!pending) return
      pending = false
      unsubscribe()
      esp.disconnectDevice()
      ctx.result.error(code, message, null)
    }

    subscribe(object {
      @Subscribe(threadMode = ThreadMode.MAIN)
      fun onEvent(event: DeviceConnectionEvent) {
        boss.d("session bus event ${event.eventType}")
        when (event.eventType) {
          ESPConstants.EVENT_DEVICE_CONNECTED -> {
            if (!pending) return
            esp.proofOfPossession = proofOfPossession
            esp.userName = ctx.username()
            esp.initSession(object : ResponseListener {
              override fun onSuccess(returnData: ByteArray?) {
                main.post {
                  if (!pending) return@post
                  pending = false
                  sessions[name] = esp
                  ctx.result.success(null)
                }
              }

              override fun onFailure(e: Exception?) {
                main.post { fail("SESSION_FAILED", "Failed to start a session with $name: ${e?.localizedMessage}") }
              }
            })
          }
          ESPConstants.EVENT_DEVICE_CONNECTION_FAILED -> fail("CONNECT_FAILED", "Failed to connect to $name")
          ESPConstants.EVENT_DEVICE_DISCONNECTED -> {
            if (pending) {
              fail("DEVICE_DISCONNECTED", "$name disconnected")
            } else if (sessions[name] === esp) {
              boss.d("session with $name disconnected")
              sessions.remove(name)
              unsubscribe()
              notifyDisconnected(name)
            }
          }
        }
      }
    })
    esp.connectBLEDevice(conn.device, conn.primaryServiceUuid)
  }

  fun send(ctx: CallContext) {
    val name = ctx.arg("deviceName") ?: return
    val path = ctx.arg("path") ?: return
    val data = ctx.arg("data") ?: return
    val esp = sessions[name]
    if (esp == null) {
      ctx.result.error("NO_SESSION", "No open session with $name", null)
      return
    }
    esp.sendDataToCustomEndPoint(path, data.toByteArray(Charsets.UTF_8), object : ResponseListener {
      override fun onSuccess(returnData: ByteArray?) {
        main.post {
          if (returnData != null) {
            ctx.result.success(String(returnData, Charsets.UTF_8))
          } else {
            ctx.result.error("SEND_FAILED", "No response from $name", null)
          }
        }
      }

      override fun onFailure(e: Exception?) {
        main.post { ctx.result.error("SEND_FAILED", "Failed to send to $name: ${e?.localizedMessage}", null) }
      }
    })
  }

  fun close(ctx: CallContext) {
    val name = ctx.arg("deviceName") ?: return
    sessions.remove(name)?.let {
      unsubscribe()
      it.disconnectDevice()
    }
    ctx.result.success(null)
  }

  /**
   * Closes every session. [notify] reports them as disconnected, for closes Flutter didn't ask for.
   */
  fun closeAll(notify: Boolean = false) {
    unsubscribe()
    sessions.forEach { (name, esp) ->
      esp.disconnectDevice()
      if (notify) notifyDisconnected(name)
    }
    sessions.clear()
  }

  private fun notifyDisconnected(name: String) {
    main.post { boss.sessionEvents?.success(mapOf("deviceName" to name, "event" to "disconnected")) }
  }
}


/** FlutterEspBleProvPlugin */
class FlutterEspBleProvPlugin : FlutterPlugin, MethodCallHandler, ActivityAware, PluginRegistry.ActivityResultListener {

  private val logTag = "FlutterEspBleProvChannel"
  private val boss = Boss()
  private lateinit var channel: MethodChannel
  private lateinit var sessionEventChannel: EventChannel
  private var activityBinding: ActivityPluginBinding? = null

  override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    Log.d(logTag, "onAttachedToEngine: $binding")
    channel = MethodChannel(binding.binaryMessenger, "flutter_esp_ble_prov")
    channel.setMethodCallHandler(this)
    sessionEventChannel = EventChannel(binding.binaryMessenger, "flutter_esp_ble_prov/sessions")
    sessionEventChannel.setStreamHandler(object : EventChannel.StreamHandler {
      override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        boss.sessionEvents = events
      }

      override fun onCancel(arguments: Any?) {
        boss.sessionEvents = null
      }
    })
    boss.attachContext(binding.applicationContext)
  }

  override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    Log.d(logTag, "onDetachedFromEngine: $binding")
    channel.setMethodCallHandler(null)
    sessionEventChannel.setStreamHandler(null)
  }

  override fun onMethodCall(call: MethodCall, result: Result) {
    Log.d(logTag, "onMethodCall: ${call.method} ${call.arguments}")
    boss.call(call, result)
  }

  override fun onAttachedToActivity(binding: ActivityPluginBinding) {
    Log.d(logTag, "onAttachedToActivity: $binding")
    init(binding)
  }

  override fun onDetachedFromActivityForConfigChanges() {
    Log.d(logTag, "onDetachedFromActivityForConfigChanges")
    activityBinding?.let { tearDown(it) }
  }

  override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
    Log.d(logTag, "onReattachedToActivityForConfigChanges: $binding")
    init(binding)
  }

  override fun onDetachedFromActivity() {
    Log.d(logTag, "onDetachedFromActivity")
    activityBinding?.let { tearDown(it) }
  }

  override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
    Log.d(logTag, "onActivityResult $requestCode $resultCode $data")
    return false
  }

  private fun init(binding: ActivityPluginBinding) {
    activityBinding = binding;
    binding.addActivityResultListener(this)
    boss.attachBinding(binding)
    boss.attachActivity(binding.activity)
  }

  private fun tearDown(binding: ActivityPluginBinding) {
    binding.removeActivityResultListener(this)
    boss.detachBinding(binding)
    activityBinding = null;
  }
}
