import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../tv_types.dart';

// LG WebOS TV Pairing
class LGWebOSPairing {
  static WebSocketChannel? _channel;
  static String? _clientKey;

  // Step 1: Connect and request pairing
  static Future<PairingResult> requestPairing(String host) async {
    try {
      debugPrint("Connecting to LG WebOS at ws://$host:3000");
      
      final wsUrl = Uri.parse('ws://$host:3000');
      _channel = WebSocketChannel.connect(wsUrl);

      // Send register request
      final registerMsg = jsonEncode({
        'type': 'register',
        'id': 'register_0',
        'payload': {
          'forcePairing': false,
          'pairingType': 'PROMPT',
          'manifest': {
            'manifestVersion': 1,
            'appVersion': '1.0.0',
            'signed': {
              'created': '20240101',
              'appId': 'com.swipetv.remote',
              'vendorId': 'com.swipetv',
              'localizedAppNames': {
                'en-US': 'SwipeTV Remote',
              },
              'localizedVendorNames': {
                'en-US': 'SwipeTV',
              },
              'permissions': [
                'TEST_SECURE',
                'CONTROL_INPUT_TEXT',
                'CONTROL_MOUSE_AND_KEYBOARD',
                'READ_INSTALLED_APPS',
                'READ_LGE_SDX',
                'READ_NOTIFICATIONS',
                'SEARCH',
                'WRITE_SETTINGS',
                'WRITE_NOTIFICATION_ALERT',
                'CONTROL_POWER',
                'READ_CURRENT_CHANNEL',
                'READ_RUNNING_APPS',
                'READ_UPDATE_INFO',
                'UPDATE_FROM_REMOTE_APP',
                'READ_LGE_TV_INPUT_EVENTS',
                'READ_TV_CURRENT_TIME',
              ],
              'serial': '2f930e2d2cfe083771f68e4fe7bb07',
            },
          },
        },
      });

      _channel!.sink.add(registerMsg);
      debugPrint("Sent LG WebOS register request");

      return PairingResult(
        success: true,
        message: 'Check your TV and accept the pairing request',
      );
    } catch (e) {
      debugPrint("LG WebOS pairing error: $e");
      return PairingResult(
        success: false,
        message: 'Connection error: $e',
      );
    }
  }

  // Step 2: Listen for pairing response
  static Stream<PairingResult> listenForPairingResponse() async* {
    if (_channel == null) {
      yield PairingResult(success: false, message: 'Not connected');
      return;
    }

    await for (final message in _channel!.stream) {
      debugPrint("LG WebOS response: $message");
      
      try {
        final data = jsonDecode(message);
        
        if (data['type'] == 'registered') {
          _clientKey = data['payload']?['client-key'];
          
          yield PairingResult(
            success: true,
            message: 'Successfully paired!',
            authToken: _clientKey,
          );
          break;
        } else if (data['type'] == 'error') {
          yield PairingResult(
            success: false,
            message: 'Pairing rejected or failed',
          );
          break;
        }
      } catch (e) {
        debugPrint("Error parsing LG response: $e");
      }
    }
  }

  // Send button command
  static Future<bool> sendButton(String host, String token, String button) async {
    try {
      if (_channel == null) {
        final wsUrl = Uri.parse('ws://$host:3000');
        _channel = WebSocketChannel.connect(wsUrl);

        // Re-register with stored key
        final registerMsg = jsonEncode({
          'type': 'register',
          'id': 'register_0',
          'payload': {
            'client-key': token,
          },
        });
        _channel!.sink.add(registerMsg);
        await Future.delayed(const Duration(milliseconds: 500));
      }

      // Send button command
      final buttonMsg = jsonEncode({
        'type': 'request',
        'id': 'button_${DateTime.now().millisecondsSinceEpoch}',
        'uri': 'ssap://com.webos.service.tvcontrol/sendKey',
        'payload': {
          'keyCode': button,
        },
      });

      _channel!.sink.add(buttonMsg);
      debugPrint("Sent LG button: $button");
      return true;
    } catch (e) {
      debugPrint("Failed to send LG button: $e");
      return false;
    }
  }

  static void disconnect() {
    _channel?.sink.close();
    _channel = null;
  }
}
