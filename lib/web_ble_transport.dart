import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'protocol.dart';
import 'transport.dart';

@JS('lumaBle.request')
external JSPromise<JSString> _request(
    JSString legacy, JSString rgb, JSString write);
@JS('lumaBle.write')
external JSPromise<JSAny?> _write(JSUint8Array bytes, JSBoolean live);
@JS('lumaBle.disconnect')
external void _disconnect();
@JS('lumaBle.onDisconnected')
external void _onDisconnected(JSFunction callback);

class WebBleTransport implements PanelTransport {
  final _connection = StreamController<bool>.broadcast();
  PanelHardware hardware = PanelHardware.ws2812b;
  bool _ready = false;
  bool _sending = false;
  bool _liveSending = false;

  @override
  Stream<bool> get connection => _connection.stream;
  @override
  Stream<PanelDevice> scan() => const Stream.empty();

  // Called directly by the button: the JS requestDevice call precedes any await.
  Future<PanelDevice> requestAndConnect() async {
    final pending =
        _request(legacyServiceUuid.toJS, rgbServiceUuid.toJS, writeUuid.toJS);
    final info =
        jsonDecode((await pending.toDart).toDart) as Map<String, dynamic>;
    if (info['error'] case final String message) {
      throw StateError(message);
    }
    hardware = info['hardware'] == 'rgb'
        ? PanelHardware.ws2812b
        : PanelHardware.max7219;
    _ready = true;
    _onDisconnected(() {
      _ready = false;
      if (!_connection.isClosed) _connection.add(false);
    }.toJS);
    _connection.add(true);
    return PanelDevice(info['id'] as String, info['name'] as String, 0,
        hardware: hardware);
  }

  @override
  Future<void> connect(PanelDevice device) async {
    if (!_ready) throw StateError('Choisissez le panneau à nouveau.');
  }

  @override
  Future<void> sendPackets(List<List<int>> packets) async {
    if (!_ready) throw StateError('Panneau déconnecté.');
    if (_sending) throw StateError('Un envoi est déjà en cours.');
    if (packets.any((p) => p.isEmpty || p.length > 20)) {
      throw ArgumentError('Paquet Bluetooth invalide.');
    }
    _sending = true;
    try {
      for (final packet in packets) {
        await _write(Uint8List.fromList(packet).toJS, false.toJS)
            .toDart
            .timeout(const Duration(seconds: 5));
      }
    } finally {
      _sending = false;
    }
  }

  @override
  Future<void> sendLive(List<int> packet) async {
    if (!_ready) throw StateError('Panneau déconnecté.');
    if (packet.isEmpty || packet.length > 20) {
      throw ArgumentError('Paquet Bluetooth invalide.');
    }
    if (_sending || _liveSending) return;
    _liveSending = true;
    try {
      await _write(Uint8List.fromList(packet).toJS, true.toJS)
          .toDart
          .timeout(const Duration(milliseconds: 500));
    } finally {
      _liveSending = false;
    }
  }

  @override
  Future<void> send(String kind,
      [String payload = '',
      int speedMs = 100,
      ScrollMode mode = ScrollMode.auto,
      PanelAlphabet alphabet = PanelAlphabet.latin]) async {
    await sendPackets(
        encodeCommand(kind, 1, payload, speedMs, mode, alphabet, hardware));
  }

  @override
  Future<void> disconnect() async {
    _ready = false;
    _disconnect();
  }

  @override
  Future<void> dispose() async {
    await disconnect();
    await _connection.close();
  }
}
