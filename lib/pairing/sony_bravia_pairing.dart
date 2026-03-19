import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../tv_types.dart';

// Sony Bravia TV Pairing
class SonyBraviaPairing {
  // Step 1: Request pairing
  static Future<PairingResult> requestPairing(String host) async {
    try {
      debugPrint("Sending Sony Bravia pairing request to $host");
      
      final url = Uri.parse('http://$host/sony/accessControl');
      
      final response = await http.post(
        url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'method': 'actRegister',
          'params': [
            {
              'clientid': 'SwipeTV:${DateTime.now().millisecondsSinceEpoch}',
              'nickname': 'SwipeTV Remote',
            },
            [
              {'value': 'yes', 'function': 'WOL'}
            ]
          ],
          'id': 1,
          'version': '1.0',
        }),
      ).timeout(const Duration(seconds: 5));

      debugPrint("Sony response: ${response.statusCode} - ${response.body}");

      if (response.statusCode == 200) {
        return PairingResult(
          success: true,
          message: 'Check your TV for the pairing code',
        );
      } else {
        return PairingResult(
          success: false,
          message: 'Failed to request pairing',
        );
      }
    } catch (e) {
      debugPrint("Sony pairing error: $e");
      return PairingResult(
        success: false,
        message: 'Connection error: $e',
      );
    }
  }

  // Step 2: Verify pairing
  static Future<PairingResult> verifyPairing(String host, String code) async {
    try {
      debugPrint("Verifying Sony Bravia code: $code");
      
      final url = Uri.parse('http://$host/sony/accessControl');
      
      final response = await http.post(
        url,
        headers: {
          'Content-Type': 'application/json',
          'X-Auth-PSK': code,
        },
        body: jsonEncode({
          'method': 'actRegister',
          'params': [
            {
              'clientid': 'SwipeTV:${DateTime.now().millisecondsSinceEpoch}',
              'nickname': 'SwipeTV Remote',
            },
            [
              {'value': 'yes', 'function': 'WOL'}
            ]
          ],
          'id': 2,
          'version': '1.0',
        }),
      ).timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['error'] == null) {
          return PairingResult(
            success: true,
            message: 'Successfully paired!',
            authToken: code,
          );
        }
      }
      
      return PairingResult(
        success: false,
        message: 'Invalid pairing code',
      );
    } catch (e) {
      debugPrint("Sony verification error: $e");
      return PairingResult(
        success: false,
        message: 'Verification error: $e',
      );
    }
  }

  // Send IRCC command
  static Future<bool> sendCommand(String host, String token, String command) async {
    try {
      final url = Uri.parse('http://$host/sony/IRCC');
      
      final response = await http.post(
        url,
        headers: {
          'Content-Type': 'text/xml',
          'X-Auth-PSK': token,
          'SOAPACTION': '"urn:schemas-sony-com:service:IRCC:1#X_SendIRCC"',
        },
        body: '''<?xml version="1.0"?>
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
  <s:Body>
    <u:X_SendIRCC xmlns:u="urn:schemas-sony-com:service:IRCC:1">
      <IRCCCode>$command</IRCCCode>
    </u:X_SendIRCC>
  </s:Body>
</s:Envelope>''',
      ).timeout(const Duration(seconds: 2));

      return response.statusCode == 200;
    } catch (e) {
      debugPrint("Failed to send Sony command: $e");
      return false;
    }
  }
}
