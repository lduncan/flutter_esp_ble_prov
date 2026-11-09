import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'flutter_esp_ble_prov_platform_interface.dart';

/// An implementation of [FlutterEspBleProvPlatform] that uses method channels.
class MethodChannelFlutterEspBleProv extends FlutterEspBleProvPlatform {
  /// The method channel used to interact with the native platform.
  @visibleForTesting
  final methodChannel = const MethodChannel('flutter_esp_ble_prov');

  @override
  Future<String?> getPlatformVersion() async {
    final version =
        await methodChannel.invokeMethod<String>('getPlatformVersion');
    return version;
  }

  @override
  Future<List<String>> scanBleDevices(String prefix) async {
    final args = {'prefix': prefix};
    final raw =
        await methodChannel.invokeMethod<List<Object?>>('scanBleDevices', args);
    final List<String> devices = [];
    if (raw != null) {
      devices.addAll(raw.cast<String>());
    }
    return devices;
  }

  @override
  Future<List<String>> scanWifiNetworks(
      String deviceName, String proofOfPossession, {String? username}) async {
    final args = {
      'deviceName': deviceName,
      'proofOfPossession': proofOfPossession,
      'username': username,
    };
    final raw = await methodChannel.invokeMethod<List<Object?>>(
        'scanWifiNetworks', args);
    final List<String> networks = [];
    if (raw != null) {
      networks.addAll(raw.cast<String>());
    }
    return networks;
  }

  @override
  Future<String?> customConfigure(
      String deviceName, String proofOfPossession, String path, String data, String ssid, String passphrase,
      {String? username}) async {
    final args = {
      'deviceName': deviceName,
      'proofOfPossession': proofOfPossession,
      'path': path,
      'data': data,
      'ssid': ssid,
      'passphrase': passphrase,
      'username': username,
    };
    return await methodChannel.invokeMethod<String?>(
        'customConfigure', args);
  }

  @override
  Future<bool?> provisionWifi(String deviceName, String proofOfPossession,
      String ssid, String passphrase, {String? username}) async {
    final args = {
      'deviceName': deviceName,
      'proofOfPossession': proofOfPossession,
      'ssid': ssid,
      'passphrase': passphrase,
      'username': username,
    };
    return await methodChannel.invokeMethod<bool?>('provisionWifi', args);
  }
}
