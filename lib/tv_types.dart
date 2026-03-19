// TV Types and Models
enum TVType {
  androidTV,
  unknown,
}

class TVDevice {
  final String name;
  final String host;
  final int port;
  final TVType type;
  String? authToken;

  TVDevice({
    required this.name,
    required this.host,
    required this.port,
    required this.type,
    this.authToken,
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'host': host,
        'port': port,
        'type': type.toString(),
        'authToken': authToken,
      };

  factory TVDevice.fromJson(Map<String, dynamic> json) => TVDevice(
        name: json['name'],
        host: json['host'],
        port: json['port'],
        type: TVType.values.firstWhere(
          (e) => e.toString() == json['type'],
          orElse: () => TVType.unknown,
        ),
        authToken: json['authToken'],
      );
}

class PairingResult {
  final bool success;
  final String? message;
  final String? authToken;

  PairingResult({
    required this.success,
    this.message,
    this.authToken,
  });
}
