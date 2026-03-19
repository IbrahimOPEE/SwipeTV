import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'tv_types.dart';

// Storage for TV devices and auth tokens
class TVStorage {
  static const String _keyPairedDevices = 'paired_tv_devices';
  static const String _keyLastConnected = 'last_connected_tv';

  // Save paired device
  static Future<void> savePairedDevice(TVDevice device) async {
    final prefs = await SharedPreferences.getInstance();
    
    // Get existing devices
    final devices = await getPairedDevices();
    
    // Remove existing device with same host
    devices.removeWhere((d) => d.host == device.host);
    
    // Add new device
    devices.add(device);
    
    // Save
    final jsonList = devices.map((d) => d.toJson()).toList();
    await prefs.setString(_keyPairedDevices, jsonEncode(jsonList));
  }

  // Get all paired devices
  static Future<List<TVDevice>> getPairedDevices() async {
    final prefs = await SharedPreferences.getInstance();
    final jsonString = prefs.getString(_keyPairedDevices);
    
    if (jsonString == null) return [];
    
    final List<dynamic> jsonList = jsonDecode(jsonString);
    return jsonList.map((json) => TVDevice.fromJson(json)).toList();
  }

  // Get device by host
  static Future<TVDevice?> getDeviceByHost(String host) async {
    final devices = await getPairedDevices();
    try {
      return devices.firstWhere((d) => d.host == host);
    } catch (e) {
      return null;
    }
  }

  // Save last connected device
  static Future<void> saveLastConnected(TVDevice device) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyLastConnected, jsonEncode(device.toJson()));
  }

  // Get last connected device
  static Future<TVDevice?> getLastConnected() async {
    final prefs = await SharedPreferences.getInstance();
    final jsonString = prefs.getString(_keyLastConnected);
    
    if (jsonString == null) return null;
    
    return TVDevice.fromJson(jsonDecode(jsonString));
  }

  // Remove paired device
  static Future<void> removePairedDevice(String host) async {
    final prefs = await SharedPreferences.getInstance();
    final devices = await getPairedDevices();
    
    devices.removeWhere((d) => d.host == host);
    
    final jsonList = devices.map((d) => d.toJson()).toList();
    await prefs.setString(_keyPairedDevices, jsonEncode(jsonList));
  }

  // Clear all paired devices
  static Future<void> clearAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyPairedDevices);
    await prefs.remove(_keyLastConnected);
  }
}
