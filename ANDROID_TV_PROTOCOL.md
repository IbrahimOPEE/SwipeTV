# Android TV Remote Protocol v2 Implementation

## Overview

This implementation provides **complete Android TV / Google TV remote control** using the official **Android TV Remote Protocol v2**. This is the SAME protocol used by the official Google TV app.

## Architecture

### Protocol Details

- **Transport**: TCP Socket (default port 6466)
- **Encoding**: Protocol Buffers (protobuf)
- **Security**: SHA-256 hashed PIN verification
- **Connection**: Persistent socket connection for commands

### Key Components

1. **android_tv_proto.dart** - Protocol Buffer message definitions and builders
2. **pairing_service.dart** - Main service implementing pairing and command sending
3. **tv_types.dart** - Data models (TVDevice, PairingResult)

## Usage

### 1. Discovery

Use mDNS/NSD to discover Android TV devices (already implemented in your app):

```dart
final discovery = await nsd.startDiscovery('_androidtvremote2._tcp', autoResolve: true);
```

### 2. Pairing Flow

#### Step 1: Request Pairing

```dart
final result = await PairingService.pairingRequest(host, port);

if (result.success) {
  // TV will now show a PIN code on screen
  print('Check your TV for the PIN code');
}
```

#### Step 2: Verify PIN Code

```dart
final verifyResult = await PairingService.verifyCode(host, port, userEnteredPin);

if (verifyResult.success) {
  print('Paired successfully!');
  // Auth token is automatically saved
}
```

### 3. Sending Commands

Once paired, send remote control commands:

```dart
// Send a single command
await PairingService.sendCommand(host, port, 'DPAD_UP');
await PairingService.sendCommand(host, port, 'DPAD_CENTER'); // OK/Enter
await PairingService.sendCommand(host, port, 'BACK');
await PairingService.sendCommand(host, port, 'HOME');
await PairingService.sendCommand(host, port, 'VOLUME_UP');
```

### 4. Check Pairing Status

```dart
final isPaired = await PairingService.isPaired(host);
if (!isPaired) {
  // Need to pair first
}
```

### 5. Unpair

```dart
await PairingService.unpair(host);
```

## Supported Commands

### Navigation
- `DPAD_UP` - Navigate up
- `DPAD_DOWN` - Navigate down
- `DPAD_LEFT` - Navigate left
- `DPAD_RIGHT` - Navigate right
- `DPAD_CENTER` / `ENTER` / `OK` - Select/Confirm

### System
- `BACK` - Back button
- `HOME` - Home button
- `MENU` - Menu button
- `POWER` - Power on/off
- `SEARCH` - Search
- `INFO` - Info/Details

### Volume
- `VOLUME_UP` - Increase volume
- `VOLUME_DOWN` - Decrease volume
- `MUTE` - Mute/Unmute

### Media Playback
- `PLAY` - Play
- `PAUSE` - Pause
- `PLAY_PAUSE` - Toggle play/pause
- `STOP` - Stop
- `NEXT` - Next track/chapter
- `PREVIOUS` - Previous track/chapter
- `REWIND` - Rewind
- `FAST_FORWARD` - Fast forward

### Channels
- `CHANNEL_UP` - Next channel
- `CHANNEL_DOWN` - Previous channel

## Protocol Flow

### Pairing Sequence

```
Client                          TV
  |                              |
  |--- PairingRequest ---------->|
  |<-- PairingRequestAck --------|
  |                              |
  |--- PairingOption ----------->|
  |<-- PairingConfiguration -----|
  |                              |
  |--- PairingConfigurationAck ->|
  |                              |
  |    [TV shows PIN on screen]  |
  |                              |
  |--- PairingSecret (PIN) ----->|
  |<-- PairingSecretAck ---------|
  |                              |
  |    [Pairing Complete]        |
```

### Command Sequence

```
Client                          TV
  |                              |
  |--- RemoteSetActive --------->|
  |                              |
  |--- RemoteKeyInject (DOWN) -->|
  |<-- RemoteKeyInjectAck -------|
  |                              |
  |--- RemoteKeyInject (UP) ---->|
  |<-- RemoteKeyInjectAck -------|
```

## Error Handling

The service handles various error scenarios:

### Connection Errors
- **SocketException**: TV is unreachable or offline
- **TimeoutException**: TV not responding (10s timeout for pairing, 3s for commands)
- Returns `PairingResult(success: false, message: '...')`

### Pairing Errors
- **Wrong PIN**: Returns error message "Invalid PIN code"
- **Expired Session**: Returns error message "Pairing session not found"
- **TV Rejection**: Returns error message "Pairing rejected by TV"

### Command Errors
- **Not Paired**: Command silently fails, returns `false`
- **Connection Lost**: Automatically attempts reconnection
- **Unknown Command**: Returns `false`

## Connection Management

The service maintains persistent connections for better performance:

- **Connection Pooling**: Reuses existing connections when possible
- **Auto-Reconnect**: Automatically reconnects if connection is lost
- **Cleanup**: Properly closes connections on unpair

## Security

- **PIN Verification**: 4-6 digit PIN shown on TV screen
- **SHA-256 Hashing**: PIN is hashed before transmission
- **Token Storage**: Auth tokens stored securely in SharedPreferences
- **No Plain Text**: All communication uses binary protocol buffers

## Integration with Your App

Your existing `AndroidTVService` class already integrates this service:

```dart
// Request pairing
final result = await AndroidTVService().requestPairing(service);

// Verify PIN
final verifyResult = await AndroidTVService().verifyPairing(pinCode);

// Send commands
await AndroidTVService().sendKeyEvent(TVKey.dpadUp);
```

## Testing

### Test Pairing
1. Ensure TV is on and connected to same network
2. Run app and tap "Connect"
3. Select your TV from the list
4. Enter PIN shown on TV screen
5. Verify "Successfully paired!" message

### Test Commands
1. After pairing, use gesture controls
2. Swipe up/down/left/right for navigation
3. Tap for OK/Enter
4. Double-tap for Back
5. Long-press for Menu
6. Circular gesture for volume

## Troubleshooting

### TV Not Found
- Ensure TV supports Android TV Remote protocol
- Check TV is on same WiFi network
- Verify location permission is granted (required for mDNS)

### Pairing Fails
- Make sure TV remote pairing is enabled in TV settings
- Try restarting TV
- Check firewall isn't blocking port 6466

### Commands Not Working
- Verify pairing is successful
- Check TV is still on and connected
- Try unpairing and pairing again

### Connection Timeout
- TV may be in sleep mode - wake it up
- Check network connectivity
- Ensure no VPN or network isolation

## Technical Notes

### Why Protocol Buffers?
The official Android TV Remote protocol uses protobuf for:
- Compact binary format
- Efficient parsing
- Strong typing
- Cross-platform compatibility

### Why TCP Sockets?
Unlike HTTP-based approaches:
- Lower latency for real-time commands
- Persistent connection reduces overhead
- Bidirectional communication for acknowledgments
- Native protocol support

### Port 6466
This is the standard port for Android TV Remote Service v2:
- Registered with Android TV system
- Automatically advertised via mDNS
- Firewall-friendly (user-space service)

## Dependencies

```yaml
dependencies:
  http: ^1.2.0              # For future HTTP fallback
  shared_preferences: ^2.2.2 # Token storage
  crypto: ^3.0.3            # SHA-256 hashing
  protobuf: ^3.1.0          # Protocol Buffers
  fixnum: ^1.1.0            # 64-bit integers for protobuf
  nsd: ^4.0.3               # mDNS discovery
```

## Comparison with Other Approaches

| Approach | Protocol | Pros | Cons |
|----------|----------|------|------|
| **This Implementation** | Android TV Remote v2 | Official protocol, reliable, full feature support | Requires pairing |
| HTTP REST API | HTTP/JSON | Simple | Not standard, limited TV support |
| ADB | A