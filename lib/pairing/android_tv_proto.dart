// Android TV Remote Protocol v2 - Protocol Buffer Definitions
// This implements the same protocol used by the official Google TV app

import 'dart:typed_data';
import 'package:fixnum/fixnum.dart';

/// Message types for Android TV Remote Protocol v2
enum MessageType {
  pairingRequest(0x0A),
  pairingRequestAck(0x0B),
  pairingOption(0x0C),
  pairingConfiguration(0x0D),
  pairingConfigurationAck(0x0E),
  pairingSecret(0x0F),
  pairingSecretAck(0x10),
  remoteKeyInject(0x64),
  remoteKeyInjectAck(0x65),
  remoteSetActive(0x66),
  remoteSetVolumeLevel(0x67),
  remoteAdjustVolumeLevel(0x68),
  remoteResetPreferredAudioDevice(0x69),
  remoteSetMute(0x6A),
  remoteError(0x6B),
  remoteStart(0x6C),
  remotePing(0x6D),
  remotePingResponse(0x6E),
  remoteImeKeyInject(0x6F),
  remoteImeShowRequest(0x70),
  remoteImeBatchEdit(0x71),
  remoteVoiceBegin(0x72),
  remoteVoicePayload(0x73),
  remoteVoiceEnd(0x74);

  final int value;
  const MessageType(this.value);

  static MessageType? fromValue(int value) {
    for (var type in MessageType.values) {
      if (type.value == value) return type;
    }
    return null;
  }
}

/// Key codes for Android TV remote control
enum RemoteKeyCode {
  unknown(0),
  keycodeDpadUp(19),
  keycodeDpadDown(20),
  keycodeDpadLeft(21),
  keycodeDpadRight(22),
  keycodeDpadCenter(23),
  keycodeBack(4),
  keycodeHome(3),
  keycodeMenu(82),
  keycodeVolumeUp(24),
  keycodeVolumeDown(25),
  keycodeMute(164),
  keycodePower(26),
  keycodeChannelUp(166),
  keycodeChannelDown(167),
  keycodeMediaPlay(126),
  keycodeMediaPause(127),
  keycodeMediaPlayPause(85),
  keycodeMediaStop(86),
  keycodeMediaNext(87),
  keycodeMediaPrevious(88),
  keycodeMediaRewind(89),
  keycodeMediaFastForward(90),
  keycodeSearch(84),
  keycodeInfo(165);

  final int value;
  const RemoteKeyCode(this.value);
}

/// Direction for key events
enum RemoteDirection {
  start(0),
  end(1);

  final int value;
  const RemoteDirection(this.value);
}

/// Pairing encoding options
enum PairingEncoding {
  encodingNone(0),
  encodingHexadecimal(1);

  final int value;
  const PairingEncoding(this.value);
}

/// Protocol Buffer Message Builder
class ProtoMessage {
  final BytesBuilder _buffer = BytesBuilder();

  /// Write a varint (variable-length integer)
  void writeVarint(int value) {
    while (value > 0x7F) {
      _buffer.addByte((value & 0x7F) | 0x80);
      value >>= 7;
    }
    _buffer.addByte(value & 0x7F);
  }

  /// Write a field with tag and value
  void writeField(int fieldNumber, int wireType, dynamic value) {
    final tag = (fieldNumber << 3) | wireType;
    writeVarint(tag);

    if (wireType == 0) {
      // Varint
      writeVarint(value as int);
    } else if (wireType == 2) {
      // Length-delimited (string/bytes)
      if (value is String) {
        final bytes = Uint8List.fromList(value.codeUnits);
        writeVarint(bytes.length);
        _buffer.add(bytes);
      } else if (value is Uint8List) {
        writeVarint(value.length);
        _buffer.add(value);
      }
    }
  }

  /// Write string field
  void writeString(int fieldNumber, String value) {
    writeField(fieldNumber, 2, value);
  }

  /// Write int32 field
  void writeInt32(int fieldNumber, int value) {
    writeField(fieldNumber, 0, value);
  }

  /// Write enum field
  void writeEnum(int fieldNumber, int value) {
    writeField(fieldNumber, 0, value);
  }

  /// Get the built message bytes
  Uint8List toBytes() => _buffer.toBytes();
}

/// Protocol Buffer Message Parser
class ProtoParser {
  final Uint8List _data;
  int _position = 0;

  ProtoParser(this._data);

  bool get hasMore => _position < _data.length;

  /// Read a varint
  int readVarint() {
    int result = 0;
    int shift = 0;

    while (_position < _data.length) {
      final byte = _data[_position++];
      result |= (byte & 0x7F) << shift;

      if ((byte & 0x80) == 0) {
        return result;
      }

      shift += 7;
      if (shift >= 64) {
        throw Exception('Varint too long');
      }
    }

    throw Exception('Unexpected end of data');
  }

  /// Read a field
  Map<String, dynamic> readField() {
    if (!hasMore) {
      throw Exception('No more fields');
    }

    final tag = readVarint();
    final fieldNumber = tag >> 3;
    final wireType = tag & 0x7;

    dynamic value;

    if (wireType == 0) {
      // Varint
      value = readVarint();
    } else if (wireType == 2) {
      // Length-delimited
      final length = readVarint();
      value = _data.sublist(_position, _position + length);
      _position += length;
    } else {
      throw Exception('Unsupported wire type: $wireType');
    }

    return {
      'fieldNumber': fieldNumber,
      'wireType': wireType,
      'value': value,
    };
  }

  /// Parse all fields into a map
  Map<int, dynamic> parseAll() {
    final fields = <int, dynamic>{};

    while (hasMore) {
      try {
        final field = readField();
        fields[field['fieldNumber']] = field['value'];
      } catch (e) {
        break;
      }
    }

    return fields;
  }
}

/// Message builders for Android TV Remote Protocol

class PairingRequestMessage {
  static Uint8List build(String clientName, String serviceName) {
    final msg = ProtoMessage();
    msg.writeString(1, serviceName); // service_name
    msg.writeString(2, clientName); // client_name
    return msg.toBytes();
  }
}

class PairingOptionMessage {
  static Uint8List build({
    PairingEncoding inputEncoding = PairingEncoding.encodingHexadecimal,
    PairingEncoding outputEncoding = PairingEncoding.encodingHexadecimal,
  }) {
    final msg = ProtoMessage();
    msg.writeEnum(1, inputEncoding.value); // input_encoding
    msg.writeEnum(2, outputEncoding.value); // output_encoding
    return msg.toBytes();
  }
}

class PairingConfigurationMessage {
  static Uint8List build(PairingEncoding encoding) {
    final msg = ProtoMessage();
    msg.writeEnum(1, encoding.value); // encoding
    return msg.toBytes();
  }
}

class PairingSecretMessage {
  static Uint8List build(String secret) {
    final msg = ProtoMessage();
    msg.writeString(1, secret); // secret
    return msg.toBytes();
  }
}

class RemoteKeyInjectMessage {
  static Uint8List build(RemoteKeyCode keyCode, RemoteDirection direction) {
    final msg = ProtoMessage();
    msg.writeEnum(1, keyCode.value); // keycode
    msg.writeEnum(2, direction.value); // direction
    return msg.toBytes();
  }
}

class RemoteSetActiveMessage {
  static Uint8List build(int active) {
    final msg = ProtoMessage();
    msg.writeInt32(1, active); // active
    return msg.toBytes();
  }
}

class RemotePingMessage {
  static Uint8List build(Int64 val1) {
    final msg = ProtoMessage();
    msg.writeInt32(1, val1.toInt()); // val1
    return msg.toBytes();
  }
}

/// Wrapper for sending messages with type header
class AndroidTVMessage {
  static Uint8List wrap(MessageType type, Uint8List payload) {
    final buffer = BytesBuilder();
    
    // Write message type as single byte
    buffer.addByte(type.value);
    
    // Write payload length as varint
    final lengthMsg = ProtoMessage();
    lengthMsg.writeVarint(payload.length);
    buffer.add(lengthMsg.toBytes());
    
    // Write payload
    buffer.add(payload);
    
    return buffer.toBytes();
  }

  static Map<String, dynamic>? unwrap(Uint8List data) {
    if (data.isEmpty) return null;

    try {
      int position = 0;
      
      // Read message type
      final messageType = MessageType.fromValue(data[position++]);
      if (messageType == null) return null;

      // Read payload length
      final parser = ProtoParser(data.sublist(position));
      final payloadLength = parser.readVarint();
      position += (data.length - position - payloadLength);

      // Read payload
      final payload = data.sublist(position, position + payloadLength);

      return {
        'type': messageType,
        'payload': payload,
      };
    } catch (e) {
      return null;
    }
  }
}
