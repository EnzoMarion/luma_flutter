import 'dart:async';
import 'protocol.dart';
import 'transport.dart';

class WebBleTransport implements PanelTransport {
  PanelHardware hardware = PanelHardware.ws2812b;
  Future<PanelDevice> requestAndConnect() =>
      Future.error(UnsupportedError('Bluetooth Web indisponible.'));
  @override
  Stream<bool> get connection => const Stream.empty();
  @override
  Stream<PanelDevice> scan() => const Stream.empty();
  @override
  Future<void> connect(PanelDevice device) async {}
  @override
  Future<void> send(String kind,
      [String payload = '',
      int speedMs = 100,
      ScrollMode mode = ScrollMode.auto,
      PanelAlphabet alphabet = PanelAlphabet.latin]) async {}
  @override
  Future<void> sendPackets(List<List<int>> packets) async {}
  @override
  Future<void> sendLive(List<int> packet) async {}
  @override
  Future<void> disconnect() async {}
  @override
  Future<void> dispose() async {}
}
