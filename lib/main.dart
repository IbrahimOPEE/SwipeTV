import 'dart:math';
import 'package:flutter/material.dart';
import 'package:nsd/nsd.dart' as nsd;
import 'package:permission_handler/permission_handler.dart';
import 'pairing_service.dart';
import 'tv_types.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SwipeTV',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
      ),
      home: const MyHomePage(),
    );
  }
}

// --- Android TV Service Architecture ---

// Helper function to clean up device names
String cleanDeviceName(String? name) {
  if (name == null || name.isEmpty) return 'Unknown Device';
  
  // Remove common suffixes and clean up the name
  String cleaned = name;
  
  // Remove UUID-like suffixes (e.g., "Y-Series-75a72637" -> "Y-Series")
  // Pattern: Remove hyphen followed by 8 or more alphanumeric characters at the end
  cleaned = cleaned.replaceAll(RegExp(r'-[a-zA-Z0-9]{8,}$'), '');
  
  // Replace remaining hyphens with spaces
  cleaned = cleaned.replaceAll('-', ' ');
  
  // Remove extra spaces
  cleaned = cleaned.replaceAll(RegExp(r'\s+'), ' ').trim();
  
  return cleaned;
}

enum TVKey {
  dpadUp,
  dpadDown,
  dpadLeft,
  dpadRight,
  enter,
  back,
  home,
  menu,
  volumeUp,
  volumeDown,
}

class AndroidTVService {
  // Singleton pattern
  static final AndroidTVService _instance = AndroidTVService._internal();
  factory AndroidTVService() => _instance;
  AndroidTVService._internal();

  TVDevice? currentDevice;
  nsd.Discovery? _discovery;

  bool get isConnected => currentDevice?.authToken != null;

  // Real mDNS Discovery - Android TV only
  Future<void> startScanning(Function(nsd.Service) onDeviceFound) async {
    final serviceTypes = [
      '_androidtvremote2._tcp',
      '_googlecast._tcp',
      '_androidtvremote._tcp',
    ];

    for (final serviceType in serviceTypes) {
      try {
        debugPrint("Starting scan for $serviceType...");
        final discovery = await nsd.startDiscovery(serviceType, autoResolve: true);
        
        if (_discovery == null) {
          _discovery = discovery;
        }
        
        discovery.addServiceListener((service, status) {
          debugPrint('Service event: ${service.name} - Status: $status');
          if (status == nsd.ServiceStatus.found) {
            debugPrint('Found service: ${service.name} at ${service.host}:${service.port}');
            onDeviceFound(service);
          }
        });
      } catch (e) {
        debugPrint("Discovery failed for $serviceType: $e");
      }
    }
  }

  Future<void> stopScanning() async {
    if (_discovery != null) {
      await nsd.stopDiscovery(_discovery!);
      _discovery = null;
    }
  }

  // Request pairing - TV will show PIN code
  Future<PairingResult> requestPairing(nsd.Service service) async {
    debugPrint("Requesting pairing for: ${service.name}");
    
    final host = service.host ?? '';
    // Port 6467 is required for the initial pairing process (TLS handshake)
    // even if mDNS advertises 6466.
    const pairingPort = 6467;
    final devicePort = service.port ?? 6466;

    // Send pairing request using the real Google TV API
    final result = await PairingService.pairingRequest(host, pairingPort);
    
    if (result.success) {
      // Store device info temporarily
      currentDevice = TVDevice(
        name: service.name ?? 'Android TV',
        host: host,
        port: devicePort, // Use the command port (6466) for subsequent commands
        type: TVType.androidTV,
      );
    }
    
    return result;
  }

  // Verify pairing code entered by user
  Future<PairingResult> verifyPairing(String code) async {
    if (currentDevice == null) {
      return PairingResult(
        success: false,
        message: 'No device to pair with',
      );
    }

    // Verify using the real Google TV API
    // Must use the pairing port (6467) to find the active connection
    final result = await PairingService.verifyCode(
      currentDevice!.host,
      6467,
      code,
    );

    if (result.success && result.authToken != null) {
      // Update device with auth token
      currentDevice!.authToken = result.authToken;
      debugPrint("Device paired successfully!");
    }

    return result;
  }

  // Send key event using command API
  Future<void> sendKeyEvent(TVKey key) async {
    if (!isConnected || currentDevice == null) {
      debugPrint("Not connected. Command ignored: $key");
      return;
    }
    
    final command = _mapTVKeyToCommand(key);
    final success = await PairingService.sendCommand(
      currentDevice!.host,
      currentDevice!.port,
      command,
    );
    
    debugPrint("Sent Key: $key (command: $command) - Success: $success");
  }

  String _mapTVKeyToCommand(TVKey key) {
    switch (key) {
      case TVKey.dpadUp:
        return 'DPAD_UP';
      case TVKey.dpadDown:
        return 'DPAD_DOWN';
      case TVKey.dpadLeft:
        return 'DPAD_LEFT';
      case TVKey.dpadRight:
        return 'DPAD_RIGHT';
      case TVKey.enter:
        return 'DPAD_CENTER';
      case TVKey.back:
        return 'BACK';
      case TVKey.home:
        return 'HOME';
      case TVKey.menu:
        return 'MENU';
      case TVKey.volumeUp:
        return 'VOLUME_UP';
      case TVKey.volumeDown:
        return 'VOLUME_DOWN';
    }
  }

  void disconnect() {
    currentDevice = null;
  }
}

// --- Main UI ---

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key});

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> with SingleTickerProviderStateMixin {
  final AndroidTVService _tvService = AndroidTVService();
  
  // Animation for the center circle
  Offset _offset = Offset.zero;
  late AnimationController _controller;
  late Animation<Offset> _animation;

  @override
  void initState() {
    super.initState();

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    )..addListener(() {
        setState(() {
          _offset = _animation.value;
        });
      });

    // Request permissions on app startup
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _requestPermissionsOnStartup();
    });
  }

  void _requestPermissionsOnStartup() async {
    // Check if permission is already granted
    if (await Permission.location.isGranted) {
      return;
    }

    // Show explanation dialog first
    if (!mounted) return;
    final shouldRequest = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF2C2C2C),
        title: const Text(
          'Location Permission Required',
          style: TextStyle(color: Colors.white),
        ),
        content: const Text(
          'SwipeTV needs location permission to discover Android TV devices on your local network. This permission is only used for device discovery.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Not Now', style: TextStyle(color: Colors.grey)),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Grant Permission', style: TextStyle(color: Colors.deepPurpleAccent)),
          ),
        ],
      ),
    );

    if (shouldRequest == true) {
      await Permission.location.request();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _returnToCenter() {
    _animation = Tween<Offset>(
      begin: _offset,
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutBack,
    ));
    _controller.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      body: Stack(
        children: [
          // The Gesture Pad handles all touch inputs
          GesturePad(
            onPanUpdate: (delta) {
              setState(() {
                _offset += delta;
              });
            },
            onPanEnd: () => _returnToCenter(),
            onCommand: (key) {
              _tvService.sendKeyEvent(key);
            },
            child: Center(
              child: Transform.translate(
                offset: _offset,
                child: Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.white.withOpacity(0.2),
                        blurRadius: 20,
                        spreadRadius: 5,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // Three dots icon
          Positioned(
            top: 40,
            left: 20,
            child: PopupMenuButton<String>(
                offset: const Offset(0, 40),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                icon: const Icon(
                  Icons.more_vert,
                  color: Colors.white,
                  size: 28,
                ),
                color: const Color(0xFF1E1E1E),
                onSelected: (value) {
                  if (value == 'Connect') {
                    showModalBottomSheet(
                      context: context,
                      isScrollControlled: true,
                      backgroundColor: const Color(0xFF2C2C2C),
                      shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.only(
                          topLeft: Radius.circular(24),
                          topRight: Radius.circular(24),
                        ),
                      ),
                      builder: (context) => const ConnectSheet(),
                    );
                  }
                },
                itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
                  const PopupMenuItem<String>(
                    value: 'Connect',
                    child: Row(
                      children: [
                        Icon(Icons.cast, color: Colors.white, size: 20),
                        SizedBox(width: 12),
                        Text(
                          'Connect',
                          style: TextStyle(color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'Layout',
                    child: Row(
                      children: [
                        Icon(Icons.grid_view, color: Colors.white, size: 20),
                        SizedBox(width: 12),
                        Text(
                          'Layout',
                          style: TextStyle(color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
          ),
        ],
      ),
    );
  }
}

// --- Gesture Logic ---

class GesturePad extends StatefulWidget {
  final Widget child;
  final Function(Offset) onPanUpdate;
  final VoidCallback onPanEnd;
  final Function(TVKey) onCommand;

  const GesturePad({
    super.key,
    required this.child,
    required this.onPanUpdate,
    required this.onPanEnd,
    required this.onCommand,
  });

  @override
  State<GesturePad> createState() => _GesturePadState();
}

class _GesturePadState extends State<GesturePad> {
  Offset _startPosition = Offset.zero;
  double _lastAngle = 0.0;
  double _cumulativeAngle = 0.0;
  bool _isCircularMotion = false;
  
  // Thresholds
  static const double swipeThreshold = 50.0;
  static const double circleThreshold = 0.5; // Radians

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => widget.onCommand(TVKey.enter),
      onDoubleTap: () => widget.onCommand(TVKey.back),
      onLongPress: () => widget.onCommand(TVKey.menu),
      onPanStart: (details) {
        _startPosition = details.localPosition;
        _lastAngle = _getAngle(details.localPosition);
        _cumulativeAngle = 0.0;
        _isCircularMotion = false;
      },
      onPanUpdate: (details) {
        widget.onPanUpdate(details.delta);

        // Calculate circular motion
        final currentAngle = _getAngle(details.localPosition);
        double diff = currentAngle - _lastAngle;
        
        // Handle wrap-around (e.g. 359 -> 1 degree)
        if (diff > pi) diff -= 2 * pi;
        if (diff < -pi) diff += 2 * pi;

        _cumulativeAngle += diff;
        _lastAngle = currentAngle;

        // Detect Volume Circle
        if (_cumulativeAngle.abs() > circleThreshold) {
          _isCircularMotion = true;
          if (_cumulativeAngle > 0) {
            widget.onCommand(TVKey.volumeUp);
            _cumulativeAngle -= circleThreshold;
          } else {
            widget.onCommand(TVKey.volumeDown);
            _cumulativeAngle += circleThreshold;
          }
        }
      },
      onPanEnd: (details) {
        widget.onPanEnd();

        // If it wasn't a circle, check for swipe
        if (!_isCircularMotion) {
          final dx = details.velocity.pixelsPerSecond.dx;
          final dy = details.velocity.pixelsPerSecond.dy;
          
          // Simple swipe detection based on velocity
          if (dx.abs() > dy.abs()) {
            // Horizontal
            if (dx.abs() > 500) { // Velocity threshold
              widget.onCommand(dx > 0 ? TVKey.dpadRight : TVKey.dpadLeft);
            }
          } else {
            // Vertical
            if (dy.abs() > 500) {
              widget.onCommand(dy > 0 ? TVKey.dpadDown : TVKey.dpadUp);
            }
          }
        }
      },
      child: widget.child,
    );
  }

  double _getAngle(Offset position) {
    // Calculate angle relative to center of screen
    final center = MediaQuery.of(context).size.center(Offset.zero);
    return atan2(position.dy - center.dy, position.dx - center.dx);
  }
}

class ConnectSheet extends StatefulWidget {
  const ConnectSheet({super.key});

  @override
  State<ConnectSheet> createState() => _ConnectSheetState();
}

class _ConnectSheetState extends State<ConnectSheet> {
  final List<nsd.Service> _devices = [];
  bool _isSearching = true;

  @override
  void initState() {
    super.initState();
    _checkPermissionAndStart();
  }

  void _checkPermissionAndStart() async {
    // Check if permission is already granted
    if (await Permission.location.isGranted) {
      _startDiscovery();
      return;
    }

    // Permission not granted, show error
    if (!mounted) return;
    setState(() => _isSearching = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Location permission is required to scan for devices. Please grant it in settings.'),
        backgroundColor: Colors.orange,
        duration: Duration(seconds: 4),
      ),
    );
  }

  void _startDiscovery() async {
    setState(() => _isSearching = true);
    
    debugPrint("=== Starting device discovery ===");
    debugPrint("Location permission: ${await Permission.location.isGranted}");
    
    await AndroidTVService().startScanning((service) {
      debugPrint("Device callback triggered: ${service.name}");
      if (mounted) {
        setState(() {
          // Avoid duplicates
          if (!_devices.any((d) => d.name == service.name)) {
            debugPrint("Adding device to list: ${service.name}");
            _devices.add(service);
          }
        });
      }
    });
    
    // Stop searching animation after 10 seconds, but keep discovery active
    Future.delayed(const Duration(seconds: 10), () {
      if (mounted) {
        debugPrint("Discovery timeout - found ${_devices.length} devices");
        setState(() => _isSearching = false);
      }
    });
  }

  @override
  void dispose() {
    AndroidTVService().stopScanning();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.75,
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey[600],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 24),
          const Text(
            'Select a Device',
            style: TextStyle(
              color: Colors.white,
              fontSize: 24,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                'Available devices',
                style: TextStyle(
                  color: Colors.grey[400],
                  fontSize: 14,
                ),
              ),
              if (_isSearching) ...[
                const SizedBox(width: 12),
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 32),
          Expanded(
            child: _devices.isEmpty
                ? Center(
                    child: Text(
                      _isSearching ? 'Searching...' : 'No devices found',
                      style: TextStyle(color: Colors.grey[600]),
                    ),
                  )
                : ListView.builder(
                    itemCount: _devices.length,
                    itemBuilder: (context, index) {
                      final device = _devices[index];
                      return ListTile(
                        leading: const Icon(Icons.tv, color: Colors.white, size: 32),
                        title: Text(
                          cleanDeviceName(device.name),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          '${device.host}:${device.port}',
                          style: TextStyle(color: Colors.grey[400]),
                        ),
                        onTap: () async {
                          // Request pairing
                          showDialog(
                            context: context,
                            barrierDismissible: false,
                            builder: (context) => const Center(
                              child: CircularProgressIndicator(color: Colors.white),
                            ),
                          );

                          final result = await AndroidTVService().requestPairing(device);
                          
                          if (!mounted) return;
                          Navigator.of(context).pop(); // Close loading

                          if (!result.success) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(result.message ?? 'Failed to request pairing'),
                                backgroundColor: Colors.red,
                              ),
                            );
                            return;
                          }

                          // Show pairing dialog
                          showDialog(
                            context: context,
                            barrierDismissible: false,
                            builder: (context) => PairingDialog(
                              deviceName: device.name ?? 'TV',
                              device: device,
                              onPair: (code) async {
                                final verifyResult = await AndroidTVService().verifyPairing(code);
                                if (context.mounted) {
                                  if (verifyResult.success) {
                                    Navigator.of(context).pop(); // Close dialog
                                    Navigator.of(context).pop(); // Close sheet
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text('Successfully paired!'),
                                        backgroundColor: Colors.green,
                                      ),
                                    );
                                  } else {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(verifyResult.message ?? 'Pairing failed'),
                                        backgroundColor: Colors.red,
                                      ),
                                    );
                                  }
                                }
                              },
                            ),
                          );
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class PairingDialog extends StatefulWidget {
  final String deviceName;
  final nsd.Service device;
  final Function(String) onPair;

  const PairingDialog({
    super.key,
    required this.deviceName,
    required this.device,
    required this.onPair,
  });

  @override
  State<PairingDialog> createState() => _PairingDialogState();
}

class _PairingDialogState extends State<PairingDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF2C2C2C),
      title: const Text('Enter Code', style: TextStyle(color: Colors.white)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Enter the code displayed on ${cleanDeviceName(widget.deviceName)}', style: TextStyle(color: Colors.grey[400])),
          const SizedBox(height: 16),
          TextField(
            controller: _controller,
            keyboardType: TextInputType.text,
            textCapitalization: TextCapitalization.characters,
            style: const TextStyle(color: Colors.white, fontSize: 24, letterSpacing: 4),
            textAlign: TextAlign.center,
            decoration: const InputDecoration(
              hintText: 'Enter PIN',
              hintStyle: TextStyle(color: Colors.grey, fontSize: 16),
              enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.grey)),
              focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.deepPurple)),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
        ),
        TextButton(
          onPressed: () => widget.onPair(_controller.text),
          child: const Text('Pair', style: TextStyle(color: Colors.deepPurpleAccent)),
        ),
      ],
    );
  }
}




