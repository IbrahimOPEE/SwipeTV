import 'dart:io';
import 'package:flutter/material.dart';
import 'tv_types.dart';

// Android TV Type Detection
class TVDetector {
  static Future<TVType> detectTVType(String host, int port, String? serviceName) async {
    debugPrint("Detecting TV type for $host:$port (service: $serviceName)");

    // Check service name first
    if (serviceName != null) {
      final lowerName = serviceName.toLowerCase();
      
      if (lowerName.contains('android') || lowerName.contains('google')) {
        return TVType.androidTV;
      }
    }

    // Port-based detection
    if (port == 6466 || port == 6467) {
      return TVType.androidTV;
    }

    // Try probing Android TV port
    if (await _isPortOpen(host, 6466)) {
      debugPrint("Port 6466 open - Android TV detected");
      return TVType.androidTV;
    }

    debugPrint("Not an Android TV");
    return TVType.unknown;
  }

  static Future<bool> _isPortOpen(String host, int port) async {
    try {
      final socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(seconds: 2),
      );
      socket.destroy();
      return true;
    } catch (e) {
      return false;
    }
  }
}
