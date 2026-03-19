import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fixnum/fixnum.dart';
import 'package:basic_utils/basic_utils.dart';
import 'package:pointycastle/pointycastle.dart';
import 'package:pointycastle/export.dart' as pc;
import 'tv_types.dart';
import 'pairing/android_tv_proto.dart';
import 'utils/certificate_manager.dart';

/// Android TV Remote Protocol v2 Pairing Service
/// Implements the official Google TV Remote protocol using Protocol Buffers over TCP
/// This is the SAME protocol used by the official Google TV app
class PairingService {
  static const String _keyAuthCert = 'tv_auth_cert_';
  static const String _keyPairingState = 'tv_pairing_state_';
  static const int _defaultPort = 6467; // Port 6467 for TLS/v2
  static const Duration _connectionTimeout = Duration(seconds: 10);
  static const Duration _commandTimeout = Duration(seconds: 3);

  // Active connections cache
  static final Map<String, Socket?> _activeConnections = {};
  static final Map<String, StreamSubscription?> _connectionListeners = {};

  /// Step 1: Request pairing - TV will show a PIN code
  static Future<PairingResult> pairingRequest(String host, int port) async {
    Socket? socket;
    
    try {
      debugPrint("=== ANDROID TV PAIRING REQUEST (v2) ===");
      debugPrint("Connecting to: $host:$port");

      // Load Client Certificate
      final certs = await CertificateManager.getOrCreateCertificate();
      final securityContext = SecurityContext(withTrustedRoots: true);
      securityContext.useCertificateChainBytes(utf8.encode(certs['certificate']!));
      securityContext.usePrivateKeyBytes(utf8.encode(certs['privateKey']!));

      // Connect using TLS
      socket = await SecureSocket.connect(
        host, 
        port,
        context: securityContext,
        onBadCertificate: (cert) => true, // Accept self-signed TV certs
      ).timeout(_connectionTimeout);

      debugPrint("✓ TLS connection established");

      // Build pairing request message
      final pairingRequest = PairingRequestMessage.build(
        'SwipeTV Remote',
        '_androidtvremote2._tcp',
      );

      final message = AndroidTVMessage.wrap(
        MessageType.pairingRequest,
        pairingRequest,
      );

      // Send pairing request
      socket.add(message);
      await socket.flush();
      debugPrint("✓ Pairing request sent");

      // Wait for pairing request acknowledgment
      final response = await _readMessage(socket, timeout: _connectionTimeout);
      
      if (response == null) {
        throw Exception('No response from TV');
      }

      if (response['type'] != MessageType.pairingRequestAck) {
        throw Exception('Unexpected response type: ${response['type']}');
      }

      debugPrint("✓ Pairing request acknowledged by TV");

      // Send pairing options (hexadecimal encoding)
      final optionsMsg = PairingOptionMessage.build(
        inputEncoding: PairingEncoding.encodingHexadecimal,
        outputEncoding: PairingEncoding.encodingHexadecimal,
      );

      socket.add(AndroidTVMessage.wrap(MessageType.pairingOption, optionsMsg));
      await socket.flush();
      debugPrint("✓ Pairing options sent");

      // Wait for pairing configuration
      final configResponse = await _readMessage(socket, timeout: _connectionTimeout);
      
      if (configResponse == null || configResponse['type'] != MessageType.pairingConfiguration) {
        throw Exception('Did not receive pairing configuration');
      }

      debugPrint("✓ Pairing configuration received");

      // Send configuration acknowledgment
      final configAck = PairingConfigurationMessage.build(PairingEncoding.encodingHexadecimal);
      socket.add(AndroidTVMessage.wrap(MessageType.pairingConfigurationAck, configAck));
      await socket.flush();

      // Store socket for verification step
      final key = _getDeviceKey(host, port);
      _activeConnections[key] = socket;

      // Save pairing state
      await _savePairingState(host, 'waiting_for_pin');

      debugPrint("✓ Pairing initiated - TV should show PIN code now");

      return PairingResult(
        success: true,
        message: 'Check your TV for the pairing PIN code',
      );

    } on SocketException catch (e) {
      debugPrint("Socket error: $e");
      socket?.destroy();
      return PairingResult(
        success: false,
        message: 'Cannot connect to TV. Make sure it\'s on and reachable.',
      );
    } on TimeoutException catch (e) {
      debugPrint("Timeout: $e");
      socket?.destroy();
      return PairingResult(
        success: false,
        message: 'Connection timeout. TV may not support remote pairing.',
      );
    } catch (e) {
      debugPrint("Pairing request error: $e");
      socket?.destroy();
      return PairingResult(
        success: false,
        message: 'Pairing failed: ${e.toString()}',
      );
    }
  }

  /// Step 2: Verify the PIN code entered by user
  static Future<PairingResult> verifyCode(String host, int port, String code) async {
    try {
      debugPrint("=== VERIFY PAIRING CODE ===");
      debugPrint("Code: $code");

      final key = _getDeviceKey(host, port);
      final socket = _activeConnections[key];

      if (socket == null) {
        return PairingResult(
          success: false,
          message: 'No active pairing session. Please start pairing again.',
        );
      }

      // Calculate Secret (Client Pub + Server Pub + PIN)
      final secureSocket = socket as SecureSocket;
      final serverCert = secureSocket.peerCertificate;
      
      if (serverCert == null) {
        throw Exception('No server certificate found');
      }

      final secretHash = await _calculateSecret(
        host, 
        code, 
        serverCert.der,
      );
      debugPrint("Secret hash calculated");

      // Send pairing secret
      final secretMsg = PairingSecretMessage.build(secretHash);
      socket.add(AndroidTVMessage.wrap(MessageType.pairingSecret, secretMsg));
      await socket.flush();
      debugPrint("✓ Secret sent to TV");

      // Wait for pairing secret acknowledgment
      final response = await _readMessage(socket, timeout: _connectionTimeout);

      if (response == null) {
        throw Exception('No response from TV');
      }

      if (response['type'] == MessageType.pairingSecretAck) {
        debugPrint("✓ Pairing successful!");

        // Generate and save certificate/token
        final authToken = _generateAuthToken(host, code);
        await _saveAuthToken(host, authToken);
        await _savePairingState(host, 'paired');

        // Keep connection alive for commands
        _setupConnectionListener(key, socket);

        return PairingResult(
          success: true,
          message: 'Successfully paired with TV!',
          authToken: authToken,
        );
      } else if (response['type'] == MessageType.remoteError) {
        debugPrint("✗ Pairing failed - wrong PIN");
        socket.destroy();
        _activeConnections.remove(key);
        
        return PairingResult(
          success: false,
          message: 'Invalid PIN code. Please try again.',
        );
      } else {
        throw Exception('Unexpected response: ${response['type']}');
      }

    } on TimeoutException {
      return PairingResult(
        success: false,
        message: 'Verification timeout. Please try again.',
      );
    } catch (e) {
      debugPrint("Verification error: $e");
      final key = _getDeviceKey(host, port);
      _activeConnections[key]?.destroy();
      _activeConnections.remove(key);
      
      return PairingResult(
        success: false,
        message: 'Verification failed: ${e.toString()}',
      );
    }
  }

  /// Send remote control command to TV
  static Future<bool> sendCommand(String host, int port, String command) async {
    try {
      // Check if paired
      final authToken = await _getAuthToken(host);
      if (authToken == null) {
        debugPrint("Not paired with $host");
        return false;
      }

      // Map command string to key code
      final keyCode = _mapCommandToKeyCode(command);
      if (keyCode == null) {
        debugPrint("Unknown command: $command");
        return false;
      }

      // Get or create connection
      final socket = await _getOrCreateConnection(host, port);
      if (socket == null) {
        debugPrint("Cannot connect to TV");
        return false;
      }

      // Send key down event
      final keyDownMsg = RemoteKeyInjectMessage.build(keyCode, RemoteDirection.start);
      socket.add(AndroidTVMessage.wrap(MessageType.remoteKeyInject, keyDownMsg));
      await socket.flush();

      // Small delay between down and up
      await Future.delayed(const Duration(milliseconds: 50));

      // Send key up event
      final keyUpMsg = RemoteKeyInjectMessage.build(keyCode, RemoteDirection.end);
      socket.add(AndroidTVMessage.wrap(MessageType.remoteKeyInject, keyUpMsg));
      await socket.flush();

      debugPrint("✓ Command sent: $command");
      return true;

    } catch (e) {
      debugPrint("Send command error: $e");
      // Clear bad connection
      final key = _getDeviceKey(host, port);
      _activeConnections[key]?.destroy();
      _activeConnections.remove(key);
      return false;
    }
  }

  /// Check if TV is already paired
  static Future<bool> isPaired(String host) async {
    final token = await _getAuthToken(host);
    final state = await _getPairingState(host);
    return token != null && token.isNotEmpty && state == 'paired';
  }

  /// Get stored auth token for a TV
  static Future<String?> getAuthToken(String host) async {
    return await _getAuthToken(host);
  }

  /// Remove pairing for a TV
  static Future<void> unpair(String host) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyAuthCert + host);
    await prefs.remove(_keyPairingState + host);
    
    // Close connection
    final key = _getDeviceKey(host, _defaultPort);
    _connectionListeners[key]?.cancel();
    _activeConnections[key]?.destroy();
    _activeConnections.remove(key);
    _connectionListeners.remove(key);
    
    debugPrint("Unpaired from $host");
  }

  // ========== Private Helper Methods ==========

  static String _getDeviceKey(String host, int port) => '$host:$port';

  static Future<Socket?> _getOrCreateConnection(String host, int port) async {
    final key = _getDeviceKey(host, port);
    
    // Return existing connection if alive
    if (_activeConnections.containsKey(key)) {
      final socket = _activeConnections[key];
      if (socket != null) {
        return socket;
      }
    }

    // Create new connection
    // Create new connection
    try {
      // Load Client Certificate
      final certs = await CertificateManager.getOrCreateCertificate();
      final securityContext = SecurityContext(withTrustedRoots: true);
      securityContext.useCertificateChainBytes(utf8.encode(certs['certificate']!));
      securityContext.usePrivateKeyBytes(utf8.encode(certs['privateKey']!));

      final socket = await SecureSocket.connect(
        host, 
        port,
        context: securityContext,
        onBadCertificate: (cert) => true,
      ).timeout(_commandTimeout);
      
      _activeConnections[key] = socket;
      _setupConnectionListener(key, socket);

      // Send remote start message to activate session
      final startMsg = RemoteSetActiveMessage.build(1);
      socket.add(AndroidTVMessage.wrap(MessageType.remoteSetActive, startMsg));
      await socket.flush();

      return socket;
    } catch (e) {
      debugPrint("Connection failed: $e");
      return null;
    }
  }

  static void _setupConnectionListener(String key, Socket socket) {
    _connectionListeners[key]?.cancel();
    
    _connectionListeners[key] = socket.listen(
      (data) {
        // Handle incoming messages (acknowledgments, errors, etc.)
        final message = AndroidTVMessage.unwrap(Uint8List.fromList(data));
        if (message != null) {
          debugPrint("Received: ${message['type']}");
        }
      },
      onError: (error) {
        debugPrint("Socket error: $error");
        _activeConnections.remove(key);
        _connectionListeners[key]?.cancel();
      },
      onDone: () {
        debugPrint("Connection closed");
        _activeConnections.remove(key);
        _connectionListeners[key]?.cancel();
      },
      cancelOnError: true,
    );
  }

  static Future<Map<String, dynamic>?> _readMessage(Socket socket, {Duration? timeout}) async {
    final completer = Completer<Map<String, dynamic>?>();
    StreamSubscription? subscription;

    subscription = socket.listen(
      (data) {
        if (!completer.isCompleted) {
          final message = AndroidTVMessage.unwrap(Uint8List.fromList(data));
          completer.complete(message);
          subscription?.cancel();
        }
      },
      onError: (error) {
        if (!completer.isCompleted) {
          completer.completeError(error);
          subscription?.cancel();
        }
      },
      onDone: () {
        if (!completer.isCompleted) {
          completer.complete(null);
          subscription?.cancel();
        }
      },
      cancelOnError: true,
    );

    if (timeout != null) {
      return completer.future.timeout(timeout, onTimeout: () {
        subscription?.cancel();
        return null;
      });
    }

    return completer.future;
  }

  static Future<String> _calculateSecret(String host, String code, Uint8List serverCertBytes) async {
    // 1. Get Client Public Key
    final certs = await CertificateManager.getOrCreateCertificate();
    final clientCert = CertificateManager.getCertificateFromPem(certs['certificate']!);
    // Extract public key from bytes
    final clientPublicKey = CryptoUtils.rsaPublicKeyFromDERBytes(base64Decode(clientCert.publicKeyData.bytes!)) as RSAPublicKey;
    
    // 2. Get Server Public Key from Certificate Bytes
    // Manually convert DER to PEM
    final serverCertPem = '-----BEGIN CERTIFICATE-----\n${base64Encode(serverCertBytes)}\n-----END CERTIFICATE-----';
    final serverCert = X509Utils.x509CertificateFromPem(serverCertPem);
    final serverPublicKey = CryptoUtils.rsaPublicKeyFromDERBytes(base64Decode(serverCert.publicKeyData.bytes!)) as RSAPublicKey;

    // 3. Decode PIN (Hex)
    // The PIN is displayed as hex, e.g., "DEADBE"
    // We need to treat it as a byte array
    final pinBytes = _hexToBytes(code);

    // 4. Combine: Client Modulus + Client Exponent + Server Modulus + Server Exponent + PIN
    final clientMod = _bigIntToBytes(clientPublicKey.modulus!);
    final clientExp = _bigIntToBytes(clientPublicKey.publicExponent!);
    final serverMod = _bigIntToBytes(serverPublicKey.modulus!);
    final serverExp = _bigIntToBytes(serverPublicKey.publicExponent!);

    final List<int> data = [];
    data.addAll(clientMod);
    data.addAll(clientExp);
    data.addAll(serverMod);
    data.addAll(serverExp);
    
    // Correct PIN handling:
    // The code on TV is hex. e.g. "A1B2C3".
    // We decode it to bytes.
    data.addAll(pinBytes);

    // 5. Hash
    final hash = sha256.convert(data);
    return hash.toString(); // Returns hex string
  }

  static Uint8List _hexToBytes(String hex) {
    hex = hex.replaceAll(' ', '').toUpperCase();
    if (hex.length % 2 != 0) hex = '0$hex';
    final result = Uint8List(hex.length ~/ 2);
    for (int i = 0; i < hex.length; i += 2) {
      final num = int.parse(hex.substring(i, i + 2), radix: 16);
      result[i ~/ 2] = num;
    }
    return result;
  }

  static Uint8List _bigIntToBytes(BigInt number) {
    // Encode BigInt to bytes (big endian), removing leading zero if present
    var bytes = number.toRadixString(16);
    if (bytes.length % 2 != 0) bytes = '0$bytes';
    final result = _hexToBytes(bytes);
    
    // Remove leading 0x00 if it exists (sign byte for positive numbers in some encodings)
    // But basic_utils might handle this.
    // For the protocol, we usually want the raw modulus bytes.
    // If the first byte is 0 and the second is > 0x7F, it's a sign bit.
    if (result.isNotEmpty && result[0] == 0) {
      return result.sublist(1);
    }
    return result;
  }

  static String _generateAuthToken(String host, String secret) {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final data = '$host:$secret:$timestamp';
    final bytes = utf8.encode(data);
    final hash = sha256.convert(bytes);
    return base64Encode(hash.bytes);
  }

  static RemoteKeyCode? _mapCommandToKeyCode(String command) {
    switch (command.toUpperCase()) {
      case 'DPAD_UP':
        return RemoteKeyCode.keycodeDpadUp;
      case 'DPAD_DOWN':
        return RemoteKeyCode.keycodeDpadDown;
      case 'DPAD_LEFT':
        return RemoteKeyCode.keycodeDpadLeft;
      case 'DPAD_RIGHT':
        return RemoteKeyCode.keycodeDpadRight;
      case 'DPAD_CENTER':
      case 'ENTER':
      case 'OK':
        return RemoteKeyCode.keycodeDpadCenter;
      case 'BACK':
        return RemoteKeyCode.keycodeBack;
      case 'HOME':
        return RemoteKeyCode.keycodeHome;
      case 'MENU':
        return RemoteKeyCode.keycodeMenu;
      case 'VOLUME_UP':
        return RemoteKeyCode.keycodeVolumeUp;
      case 'VOLUME_DOWN':
        return RemoteKeyCode.keycodeVolumeDown;
      case 'MUTE':
        return RemoteKeyCode.keycodeMute;
      case 'POWER':
        return RemoteKeyCode.keycodePower;
      case 'CHANNEL_UP':
        return RemoteKeyCode.keycodeChannelUp;
      case 'CHANNEL_DOWN':
        return RemoteKeyCode.keycodeChannelDown;
      case 'PLAY':
        return RemoteKeyCode.keycodeMediaPlay;
      case 'PAUSE':
        return RemoteKeyCode.keycodeMediaPause;
      case 'PLAY_PAUSE':
        return RemoteKeyCode.keycodeMediaPlayPause;
      case 'STOP':
        return RemoteKeyCode.keycodeMediaStop;
      case 'NEXT':
        return RemoteKeyCode.keycodeMediaNext;
      case 'PREVIOUS':
        return RemoteKeyCode.keycodeMediaPrevious;
      case 'REWIND':
        return RemoteKeyCode.keycodeMediaRewind;
      case 'FAST_FORWARD':
        return RemoteKeyCode.keycodeMediaFastForward;
      case 'SEARCH':
        return RemoteKeyCode.keycodeSearch;
      case 'INFO':
        return RemoteKeyCode.keycodeInfo;
      default:
        return null;
    }
  }

  static Future<void> _savePairingState(String host, String state) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyPairingState + host, state);
  }

  static Future<String?> _getPairingState(String host) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyPairingState + host);
  }

  static Future<void> _saveAuthToken(String host, String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyAuthCert + host, token);
  }

  static Future<String?> _getAuthToken(String host) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyAuthCert + host);
  }
}
