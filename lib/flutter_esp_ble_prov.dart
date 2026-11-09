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

  /// Returns the native platform version
  Future<String?> getPlatformVersion() {
    return FlutterEspBleProvPlatform.instance.getPlatformVersion();
  }
}
