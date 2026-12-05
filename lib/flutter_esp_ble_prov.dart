import 'src/flutter_esp_ble_prov_platform_interface.dart';

/// Plugin provides core functionality to provision ESP32 devices over BLE
///
/// The security scheme (0, 1 or 2) is taken from the device's proto-ver
/// response. Security 1 and 2 use [proofOfPossession]; Security 2 also needs
/// the SRP6a `username` the device's salt and verifier were generated with.
class FlutterEspBleProv {
  /// Initiates a scan of BLE devices with the given [prefix].
  ///
  /// ESP32 Arduino demo defaults this value to "PROV_"
  Future<List<String>> scanBleDevices(String prefix) {
    return FlutterEspBleProvPlatform.instance.scanBleDevices(prefix);
  }

  /// Scan the available WiFi networks for the given [deviceName] and
  /// [proofOfPossession] string.
  Future<List<String>> scanWifiNetworks(
      String deviceName, String proofOfPossession, {String? username}) {
    return FlutterEspBleProvPlatform.instance
        .scanWifiNetworks(deviceName, proofOfPossession, username: username);
  }

  /// Send custom configuration data for
  /// the named device [deviceName] and [proofOfPossession] string.
  Future<String?> customConfigure(String deviceName, String proofOfPossession,
      String path, String data, String ssid, String passphrase, {String? username}) {
    return FlutterEspBleProvPlatform.instance
        .customConfigure(deviceName, proofOfPossession, path, data, ssid, passphrase, username: username);
  }

  /// Provision the named WiFi network at [ssid] with the given [passphrase] for
  /// the named device [deviceName] and [proofOfPossession] string.
  Future<bool?> provisionWifi(String deviceName, String proofOfPossession,
      String ssid, String passphrase, {String? username}) {
    return FlutterEspBleProvPlatform.instance
        .provisionWifi(deviceName, proofOfPossession, ssid, passphrase, username: username);
  }

  /// Connects to [deviceName] and starts a security session that stays open
  /// for [sendSessionData] until [closeSession] or the device disconnects.
  ///
  /// This avoids a new connection and handshake per request. On Android the
  /// device must first be found by [scanBleDevices], and only one session is
  /// open at a time: opening another, or any other call that connects, closes
  /// it.
  Future<void> openSession(String deviceName, String proofOfPossession,
      {String? username}) {
    return FlutterEspBleProvPlatform.instance
        .openSession(deviceName, proofOfPossession, username: username);
  }

  /// Sends [data] to the custom endpoint [path] over the open session with
  /// [deviceName] and returns the response. Throws a [PlatformException] with
  /// code `NO_SESSION` if there is no session, e.g. after a disconnect.
  Future<String?> sendSessionData(String deviceName, String path, String data) {
    return FlutterEspBleProvPlatform.instance
        .sendSessionData(deviceName, path, data);
  }

  /// Names of devices whose open session ended without [closeSession]: the
  /// device disconnected, or (on Android) another call needed the
  /// connection.
  Stream<String> get sessionDisconnects {
    return FlutterEspBleProvPlatform.instance.sessionDisconnects;
  }

  /// Closes the session with [deviceName], if there is one.
  Future<void> closeSession(String deviceName) {
    return FlutterEspBleProvPlatform.instance.closeSession(deviceName);
  }

  /// Returns the native platform version
  Future<String?> getPlatformVersion() {
    return FlutterEspBleProvPlatform.instance.getPlatformVersion();
  }
}
