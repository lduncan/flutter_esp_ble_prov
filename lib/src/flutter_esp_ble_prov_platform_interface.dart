import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'flutter_esp_ble_prov_method_channel.dart';

abstract class FlutterEspBleProvPlatform extends PlatformInterface {
  /// Constructs a FlutterEspBleProvPlatform.
  FlutterEspBleProvPlatform() : super(token: _token);

  static final Object _token = Object();

  static FlutterEspBleProvPlatform _instance = MethodChannelFlutterEspBleProv();

  /// The default instance of [FlutterEspBleProvPlatform] to use.
  ///
  /// Defaults to [MethodChannelFlutterEspBleProv].
  static FlutterEspBleProvPlatform get instance => _instance;

  /// Platform-specific implementations should set this with their own
  /// platform-specific class that extends [FlutterEspBleProvPlatform] when
  /// they register themselves.
  static set instance(FlutterEspBleProvPlatform instance) {
    PlatformInterface.verifyToken(instance, _token);
    _instance = instance;
  }

  Future<String?> getPlatformVersion() {
    throw UnimplementedError('platformVersion() has not been implemented.');
  }

  Future<List<String>> scanBleDevices(String prefix) {
    throw UnimplementedError('scanBleDevices has not been implemented.');
  }

  Future<List<String>> scanWifiNetworks(
      String deviceName, String proofOfPossession, {String? username}) {
    throw UnimplementedError('scanWifiNetworks has not been implemented.');
  }

  Future<String?> customConfigure(
      String deviceName, String proofOfPossession, String path, String data, String ssid, String passphrase,
      {String? username}) {
    throw UnimplementedError('customConfigure has not been implemented.');
  }

  Future<bool?> provisionWifi(String deviceName, String proofOfPossession,
      String ssid, String passphrase, {String? username}) {
    throw UnimplementedError('provisionWifi has not been implemented');
  }

  Future<void> openSession(String deviceName, String proofOfPossession,
      {String? username}) {
    throw UnimplementedError('openSession has not been implemented');
  }

  Future<String?> sendSessionData(String deviceName, String path, String data) {
    throw UnimplementedError('sendSessionData has not been implemented');
  }

  Future<void> closeSession(String deviceName) {
    throw UnimplementedError('closeSession has not been implemented');
  }

  Stream<String> get sessionDisconnects {
    throw UnimplementedError('sessionDisconnects has not been implemented');
  }
}
