import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:http/http.dart' as http;

import 'controller.dart';
import 'protocol.dart';

List<int> modePacket(int mode, [int seconds = 0]) {
  if (mode < 1 || mode > 9 || seconds < 0 || seconds > 5999 || (mode == 3 && seconds == 0)) {
    throw ArgumentError('Mode ou durée invalide');
  }
  return [0x40, mode, seconds & 255, (seconds >> 8) & 255, (seconds >> 16) & 255, (seconds >> 24) & 255];
}

List<int> clockPacket(DateTime now) {
  return clockSyncPacket(now);
}

List<int> schedulePacket(int index, int hour, int minute, String text) {
  final normalized = normalizeMessage(text);
  if (index < 0 || index > 1 || hour < 0 || hour > 23 || minute < 0 || minute > 59 ||
      normalized.length > 16 || !RegExp(r'^[A-Z0-9 :/]*$').hasMatch(normalized)) {
    throw ArgumentError('Utilise 16 caractères ASCII maximum : lettres, chiffres, espaces, : et /.');
  }
  return [0x44, index, hour, minute, ...ascii.encode(normalized)];
}

class ActivitiesPage extends StatefulWidget {
  final LumaController controller;
  const ActivitiesPage({super.key, required this.controller});
  @override
  State<ActivitiesPage> createState() => _ActivitiesPageState();
}

class _ActivitiesPageState extends State<ActivitiesPage> with WidgetsBindingObserver {
  static const _audio = MethodChannel('fr.projetled.luma/audio');
  int minutes = 5;
  int animation = 5;
  int maximumRpm = 6000;
  bool sending = false;
  bool audioActive = false;
  Timer? webAudioLoop;
  int demoFrame = 0;
  final SpeechToText speech = SpeechToText();
  bool speechActive = false;
  bool speechSending = false;
  bool speechOnDevice = true;
  bool speechErrorPending = false;
  int speechFailures = 0;
  String speechState = 'Arrêtée';
  String transcript = '';
  String speechHistory = '';
  final List<String> speechQueue = [];
  Timer? speechRestart;
  List<int> audioLevels = List<int>.filled(32, 0);
  String audioState = 'Arrêté';
  String obdState = 'Arrêté';
  String weatherState = '';
  String host = '';
  int rpm = 0;
  Socket? obdSocket;
  StreamIterator<List<int>>? obdInput;
  bool obdActive = false;
  bool obdPolling = false;
  Timer? obdLoop;
  final hostInput = TextEditingController();
  final schedules = List.generate(2, (i) => _ScheduleDraft(
    hour: i == 0 ? 8 : 20,
    minute: 0,
    text: i == 0 ? 'BONJOUR' : 'BONNE NUIT',
  ));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadSchedules();
    _audio.setMethodCallHandler((call) async {
      if (call.method == 'levels' && audioActive && call.arguments is List) {
        final levels = (call.arguments as List).map((v) => (v as num).toInt().clamp(0, 8)).toList();
        if (levels.length == 32) {
          if (mounted) setState(() => audioLevels = levels);
          final packet = <int>[0x50];
          for (var i = 0; i < 32; i += 2) {
            packet.add((levels[i] << 4) | levels[i + 1]);
          }
          unawaited(widget.controller.sendLive(packet));
        }
      }
    });
  }

  Future<void> _loadSchedules() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      for (var i = 0; i < 2; i++) {
        schedules[i].hour = prefs.getInt('luma.schedule.$i.hour') ?? schedules[i].hour;
        schedules[i].minute = prefs.getInt('luma.schedule.$i.minute') ?? schedules[i].minute;
        schedules[i].text.text = prefs.getString('luma.schedule.$i.text') ?? schedules[i].text.text;
      }
    });
  }

  Future<void> send(List<List<int>> packets, {String label = 'Commande'}) async {
    if (sending) return;
    setState(() => sending = true);
    final commandPackets = packets.any((packet) => packet.isNotEmpty && packet.first == 0x40)
        ? [widget.controller.settingsPacket, ...packets]
        : packets;
    final success = await widget.controller.sendPackets(commandPackets);
    if (!mounted) return;
    setState(() => sending = false);
    await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      icon: Icon(success ? Icons.check_circle_outline : Icons.error_outline),
      title: Text(success ? '$label envoyé' : 'Envoi impossible'),
      content: Text(success ? 'Transfert Bluetooth terminé. L’affichage sur le panneau n’est pas confirmé.' : widget.controller.error ?? 'Connecte le panneau puis réessaie.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Terminé'))],
    ));
  }

  Future<void> _program(int index) async {
    final item = schedules[index];
    List<int> packet;
    try { packet = schedulePacket(index, item.hour, item.minute, item.text.text); }
    catch (e) { _message('$e'); return; }
    final ok = await widget.controller.sendPackets([packet]);
    if (!mounted) return;
    if (ok) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('luma.schedule.$index.hour', item.hour);
      await prefs.setInt('luma.schedule.$index.minute', item.minute);
      await prefs.setString('luma.schedule.$index.text', item.text.text);
      _message(item.text.text.isEmpty ? 'Message programmé désactivé.' : 'Message programmé envoyé à l’ESP32. Il se déclenche seulement pendant la connexion Bluetooth.');
    } else { _message(widget.controller.error ?? 'Connecte le panneau puis réessaie.'); }
  }

  Future<void> _weather() async {
    if (sending) return;
    setState(() => weatherState = 'Recherche…');
    try {
      final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
        'latitude': '45.1885', 'longitude': '5.7245', 'current': 'temperature_2m,weather_code',
      });
      final response = await http.get(uri).timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) throw HttpException('Service météo indisponible (${response.statusCode}).');
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final current = data['current'] as Map<String, dynamic>;
      final temp = (current['temperature_2m'] as num).round();
      final code = (current['weather_code'] as num).toInt();
      final condition = switch (code) {
        0 => 'SOLEIL', 1 || 2 => 'NUAGEUX', 3 => 'COUVERT', 45 || 48 => 'BROUILLARD',
        51 || 53 || 55 || 56 || 57 || 61 || 63 || 65 || 66 || 67 || 80 || 81 || 82 => 'PLUIE',
        71 || 73 || 75 || 77 || 85 || 86 => 'NEIGE', 95 || 96 || 99 => 'ORAGE', _ => 'METEO',
      };
      final text = 'GRENOBLE ${temp}C $condition';
      final content = encodeCommand('T', 1, text, widget.controller.settings.speedMs,
          ScrollMode.appearance, PanelAlphabet.latin, widget.controller.hardware);
      final packets = [widget.controller.settingsPacket, ...content];
      final ok = await widget.controller.sendPackets(packets);
      if (!mounted) return;
      setState(() => weatherState = ok ? text : 'Envoi au panneau impossible.');
    } catch (e) {
      if (mounted) setState(() => weatherState = 'Météo indisponible : $e');
    }
  }

  Future<String> _readPrompt(StreamIterator<List<int>> input) async {
    final buffer = StringBuffer();
    while (await input.moveNext().timeout(const Duration(seconds: 2))) {
      final chunk = latin1.decode(input.current, allowInvalid: true);
      buffer.write(chunk);
      if (buffer.toString().contains('>')) break;
    }
    return buffer.toString();
  }

  Future<void> _startObd() async {
    if (kIsWeb && widget.controller.demo) {
      await _startDemoObd(); return;
    }
    final address = hostInput.text.trim();
    if (address.isEmpty || address.length > 253 || !RegExp(r'^[a-zA-Z0-9.-]+$').hasMatch(address)) {
      _message('Entre l’adresse IP ou le nom du Mac affiché par le simulateur.'); return;
    }
    await _stopAudio();
    await _stopSpeech();
    setState(() { obdState = 'Connexion…'; host = address; });
    try {
      final socket = await Socket.connect(address, 35000, timeout: const Duration(seconds: 5));
      obdSocket = socket;
      obdInput = StreamIterator<List<int>>(socket);
      for (final command in ['ATZ\r', 'ATE0\r']) {
        socket.write(command); await socket.flush(); await _readPrompt(obdInput!);
      }
      socket.write('010C\r'); await socket.flush(); await _readPrompt(obdInput!);
      final ok = await widget.controller.sendPackets([widget.controller.settingsPacket, [0x61, 1]]);
      if (!ok) throw StateError(widget.controller.error ?? 'Activation Bluetooth impossible.');
      if (!mounted) return;
      setState(() { obdActive = true; obdState = 'En attente des données'; });
      obdLoop = Timer.periodic(const Duration(milliseconds: 200), (_) => unawaited(_pollObd()));
    } catch (e) {
      await _stopObd(sendOff: false);
      if (mounted) setState(() => obdState = 'Connexion impossible : $e');
    }
  }

  Future<void> _startDemoObd() async {
    await _stopAudio();
    await _stopSpeech();
    final ok = await widget.controller.sendPackets([widget.controller.settingsPacket, [0x61, 1]]);
    if (!ok) { _message(widget.controller.error ?? 'Simulation indisponible.'); return; }
    if (!mounted) return;
    setState(() { obdActive = true; obdState = 'Simulation'; });
    obdLoop = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (!mounted || !obdActive) return;
      demoFrame++;
      final value = (maximumRpm * (0.25 + 0.65 *
          (0.5 + 0.5 * math.sin(demoFrame / 7)))).round();
      setState(() => rpm = value);
      unawaited(widget.controller.sendLive([0x60, value & 255,
          (value >> 8) & 255, maximumRpm & 255, (maximumRpm >> 8) & 255]));
    });
  }

  Future<void> _pollObd() async {
    final socket = obdSocket; final input = obdInput;
    if (!obdActive || obdPolling || socket == null || input == null) return;
    if (!widget.controller.connected) { await _stopObd(sendOff: false); return; }
    obdPolling = true;
    try {
      socket.write('010C\r'); await socket.flush();
      final response = await _readPrompt(input);
      final match = RegExp(r'41\\s*0C\\s*([0-9A-Fa-f]{2})\\s*([0-9A-Fa-f]{2})').firstMatch(response);
      if (match == null) return;
      final value = (int.parse(match.group(1)!, radix: 16) * 256 + int.parse(match.group(2)!, radix: 16)) ~/ 4;
      if (!mounted || !obdActive) return;
      setState(() { rpm = value; obdState = 'Données simulées'; });
      await widget.controller.sendLive([0x60, value & 255, (value >> 8) & 255, maximumRpm & 255, (maximumRpm >> 8) & 255]);
    } catch (e) {
      if (mounted) setState(() => obdState = 'Données en attente : $e');
    } finally {
      obdPolling = false;
    }
  }

  Future<void> _stopObd({bool sendOff = true}) async {
    obdActive = false;
    obdLoop?.cancel(); obdLoop = null;
    await obdInput?.cancel(); obdInput = null;
    obdSocket?.destroy(); obdSocket = null;
    if (sendOff && widget.controller.connected) await widget.controller.sendPackets([[0x61, 0]]);
    if (mounted) setState(() { rpm = 0; obdState = 'Arrêté'; });
  }

  Future<void> _startAudio() async {
    await _stopObd();
    await _stopSpeech();
    if (kIsWeb && widget.controller.demo) {
      final ok = await widget.controller.sendPackets([widget.controller.settingsPacket, [0x51, 1]]);
      if (!ok) { _message(widget.controller.error ?? 'Simulation indisponible.'); return; }
      if (!mounted) return;
      setState(() { audioActive = true; audioState = 'Visualisation simulée'; });
      webAudioLoop = Timer.periodic(const Duration(milliseconds: 120), (_) {
        if (!mounted || !audioActive) return;
        demoFrame++;
        final levels = List<int>.generate(32, (i) =>
            (4 + 4 * math.sin(demoFrame / 3 + i / 3)).round().clamp(0, 8));
        setState(() => audioLevels = levels);
        final packet = <int>[0x50];
        for (var i = 0; i < 32; i += 2) {
          packet.add((levels[i] << 4) | levels[i + 1]);
        }
        unawaited(widget.controller.sendLive(packet));
      });
      return;
    }
    final permission = await Permission.microphone.request();
    if (!permission.isGranted) { _message('Autorise le microphone dans les réglages Android pour utiliser le visualiseur.'); return; }
    final ok = await widget.controller.sendPackets([widget.controller.settingsPacket, [0x51, 1]]);
    if (!ok) { _message(widget.controller.error ?? 'Connecte le panneau puis réessaie.'); return; }
    try {
      await _audio.invokeMethod<void>('start');
      if (mounted) setState(() { audioActive = true; audioState = 'Écoute locale active'; });
    } on PlatformException catch (e) {
      await widget.controller.sendPackets([[0x51, 0]]);
      if (mounted) setState(() => audioState = 'Microphone indisponible : ${e.message}');
    } on MissingPluginException {
      await widget.controller.sendPackets([[0x51, 0]]);
      if (mounted) setState(() => audioState = 'Visualiseur audio Android indisponible.');
    }
  }

  Future<void> _stopAudio() async {
    if (!audioActive) return;
    audioActive = false;
    webAudioLoop?.cancel(); webAudioLoop = null;
    if (!kIsWeb) {
      try { await _audio.invokeMethod<void>('stop'); } catch (_) {}
    }
    if (widget.controller.connected) {
      await widget.controller.sendPackets([[0x51, 0]]);
    }
    if (mounted) setState(() {
      audioState = 'Arrêté';
      audioLevels = List<int>.filled(32, 0);
    });
  }

  Future<void> _startSpeech() async {
    if (speechActive) return;
    if (!widget.controller.connected) {
      _message('Connecte le panneau puis réessaie.'); return;
    }
    await _stopAudio();
    await _stopObd();
    speechOnDevice = true;
    speechErrorPending = false;
    speechFailures = 0;
    if (mounted) setState(() { speechState = 'Autorisation du microphone…'; transcript = ''; speechHistory = ''; });
    try {
      final available = await speech.initialize(
        onStatus: (status) {
          if (!speechActive || speechErrorPending || status != SpeechToText.doneStatus) return;
          _scheduleSpeechRestart(const Duration(seconds: 1));
        },
        onError: (error) {
          if (!speechActive || !mounted) return;
          speechErrorPending = true;
          if (error.errorMsg == 'error_server_disconnected' && speechOnDevice) {
            speechOnDevice = false;
            speechFailures = 0;
            setState(() => speechState = 'À l’écoute · service vocal du téléphone');
            _scheduleSpeechRestart(const Duration(seconds: 2));
          } else if (speechErrorNeedsRetry(error.errorMsg) &&
              (error.errorMsg == 'error_speech_timeout' || error.errorMsg == 'error_no_match' || ++speechFailures <= 3)) {
            _scheduleSpeechRestart(const Duration(seconds: 2));
          } else {
            unawaited(_failSpeech('Reconnaissance vocale indisponible : ${error.errorMsg}'));
          }
        },
      );
      if (!mounted) return;
      if (!available) { setState(() => speechState = 'Reconnaissance vocale indisponible sur ce téléphone.'); return; }
      final locales = kIsWeb ? const [] : await speech.locales();
      if (!mounted) return;
      if (!kIsWeb && !locales.any((locale) => locale.localeId.toLowerCase().replaceAll('-', '_').startsWith('fr'))) {
        setState(() => speechState = 'Reconnaissance française indisponible sur ce téléphone.'); return;
      }
      setState(() { speechActive = true; speechState = 'À l’écoute · français'; });
      await _listenSpeech();
    } catch (e) {
      if (mounted) setState(() => speechState = 'Reconnaissance vocale indisponible : $e');
    }
  }

  Future<void> _listenSpeech() async {
    if (!speechActive || !mounted || speech.isListening) return;
    if (!widget.controller.connected) { await _stopSpeech(); return; }
    speechErrorPending = false;
    try {
      await speech.listen(
        onResult: (result) {
          if (!speechActive || !mounted) return;
          if (result.recognizedWords.trim().isNotEmpty) speechFailures = 0;
          setState(() {
            transcript = '$speechHistory ${result.recognizedWords}'.trim();
            if (transcript.length > 500) transcript = transcript.substring(transcript.length - 500);
            if (result.finalResult) speechHistory = transcript;
          });
          if (result.finalResult && result.recognizedWords.trim().isNotEmpty) {
            final clean = cleanSpeechText(result.recognizedWords);
            if (clean.isNotEmpty) {
              speechQueue.addAll(splitSpeechText(clean));
              if (speechQueue.join(' ').length > 800) {
                while (speechQueue.join(' ').length > 800 && speechQueue.length > 1) { speechQueue.removeAt(0); }
                setState(() => speechState = 'À l’écoute · certains mots ignorés');
              }
              unawaited(_drainSpeech());
            }
          }
        },
        listenOptions: SpeechListenOptions(
          localeId: kIsWeb ? 'fr-FR' : 'fr_FR',
          onDevice: !kIsWeb && speechOnDevice, partialResults: true,
          listenMode: ListenMode.dictation,
          listenFor: const Duration(seconds: 50),
          pauseFor: const Duration(seconds: 3),
        ),
      );
    } catch (e) {
      await _failSpeech('Écoute impossible : $e');
    }
  }

  void _scheduleSpeechRestart(Duration delay) {
    speechRestart?.cancel();
    speechRestart = Timer(delay, _listenSpeech);
  }

  Future<void> _drainSpeech() async {
    if (speechSending) return;
    speechSending = true;
    try {
      while (speechActive && speechQueue.isNotEmpty) {
        if (!widget.controller.connected) { await _stopSpeech(); break; }
        var batch = speechQueue.removeAt(0);
        while (speechQueue.isNotEmpty && batch.length + 1 + speechQueue.first.length <= 55) {
          batch += ' ${speechQueue.removeAt(0)}';
        }
        final packets = [widget.controller.settingsPacket,
          ...encodeCommand('T', 1, batch, 20, ScrollMode.always,
              PanelAlphabet.latin, widget.controller.hardware)];
        final ok = await widget.controller.sendPackets(packets);
        if (!ok) {
          await _stopSpeech();
          if (mounted) setState(() => speechState = widget.controller.error ?? 'Envoi Bluetooth impossible.');
          break;
        }
        await Future<void>.delayed(Duration(milliseconds: (32 + batch.length * 6 + 5) * 20));
      }
      if (speechActive && speechQueue.isEmpty && widget.controller.connected) {
        await widget.controller.sendPackets(encodeCommand('C', 1, '', 20,
            ScrollMode.always, PanelAlphabet.latin, widget.controller.hardware));
      }
    } finally {
      speechSending = false;
      if (speechActive && speechQueue.isNotEmpty) unawaited(_drainSpeech());
    }
  }

  Future<void> _failSpeech(String message) async {
    await _stopSpeech();
    if (mounted) setState(() => speechState = message);
  }

  Future<void> _stopSpeech() async {
    final wasActive = speechActive;
    speechActive = false;
    speechRestart?.cancel(); speechRestart = null;
    speechQueue.clear();
    if (wasActive) {
      await speech.cancel();
      if (widget.controller.connected) {
        await widget.controller.sendPackets(encodeCommand('C', 1, '', 20,
            ScrollMode.always, PanelAlphabet.latin, widget.controller.hardware));
      }
    }
    if (mounted) setState(() => speechState = 'Arrêtée');
  }

  void _message(String text) {
    if (!mounted) return;
    showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      content: Text(text), actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
    ));
  }

  Widget section(String title, List<Widget> children) => Card(child: Padding(
    padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      const SizedBox(height: 12), ...children,
    ]),
  ));

  Widget audioMeter() => SizedBox(
    height: 76,
    child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      for (final level in audioLevels)
        Expanded(child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1),
          child: Container(
            height: 6 + level * 8.0,
            decoration: BoxDecoration(
              color: level == 0 ? const Color(0xff35453b) : const Color(0xffd7ff7f),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        )),
    ]),
  );

  Widget rpmMeter() {
    final lit = (rpm / maximumRpm * 32).floor().clamp(0, 32);
    return Row(children: [
      for (var i = 0; i < 32; i++)
        Expanded(child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1),
          child: Container(height: 18, decoration: BoxDecoration(
            color: i < lit ? const Color(0xffd7ff7f) : const Color(0xff35453b),
            borderRadius: BorderRadius.circular(3),
          )),
        )),
    ]);
  }

  Widget controls() => Wrap(spacing: 8, children: [
    for (final item in const [(0, 'Pause'), (1, 'Reprendre'), (2, 'Remise à zéro')])
      OutlinedButton(onPressed: sending ? null : () => send([[0x42, item.$1]], label: item.$2), child: Text(item.$2)),
  ]);

  Widget scheduleCard(int index) {
    final item = schedules[index];
    return section(index == 0 ? 'Message du matin' : 'Message du soir', [
      Row(children: [
        Expanded(child: DropdownButtonFormField<int>(initialValue: item.hour, decoration: const InputDecoration(labelText: 'Heure'),
          items: [for (var h = 0; h < 24; h++) DropdownMenuItem(value: h, child: Text('${h.toString().padLeft(2, '0')} h'))],
          onChanged: (v) { if (v != null) setState(() => item.hour = v); })),
        const SizedBox(width: 12),
        Expanded(child: DropdownButtonFormField<int>(initialValue: item.minute, decoration: const InputDecoration(labelText: 'Minute'),
        items: [for (var m = 0; m < 60; m++) DropdownMenuItem(value: m, child: Text('${m.toString().padLeft(2, '0')} min'))],
          onChanged: (v) { if (v != null) setState(() => item.minute = v); })),
      ]),
      const SizedBox(height: 12),
      TextField(controller: item.text, maxLength: 16, textCapitalization: TextCapitalization.characters,
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[a-zA-Z0-9 :/]'))], decoration: const InputDecoration(labelText: 'Texte programmé')),
      FilledButton(onPressed: sending ? null : () => _program(index), child: Text(item.text.text.isEmpty ? 'Désactiver' : 'Programmer')),
    ]);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) { unawaited(_stopAudio()); unawaited(_stopObd()); unawaited(_stopSpeech()); }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _audio.setMethodCallHandler(null);
    unawaited(_stopAudio()); unawaited(_stopObd()); unawaited(_stopSpeech());
    hostInput.dispose(); for (final item in schedules) { item.text.dispose(); }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Activités')),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      Text(kIsWeb ? 'Explore les mêmes activités en mode démonstration, sans panneau physique.'
          : 'Les activités avancées nécessitent le firmware ESP32-C3 récent de ton collègue.'),
      section('Horloge', [
        const Text('Heure, date et jour alternent sur le panneau.'),
        FilledButton(onPressed: sending ? null : () => send([clockPacket(DateTime.now()), modePacket(1)], label: 'Horloge'), child: const Text('Afficher l’horloge')),
      ]),
      section('Chronomètre', [
        FilledButton(onPressed: sending ? null : () => send([modePacket(2)], label: 'Chronomètre'), child: const Text('Démarrer à zéro')),
        controls(),
      ]),
      section('Minuteur', [
        Row(children: [
          IconButton(onPressed: minutes > 1 ? () => setState(() => minutes--) : null, icon: const Icon(Icons.remove)),
          Text('$minutes min'),
          IconButton(onPressed: minutes < 99 ? () => setState(() => minutes++) : null, icon: const Icon(Icons.add)),
        ]),
        FilledButton(onPressed: sending ? null : () => send([modePacket(3, minutes * 60)], label: 'Minuteur'), child: const Text('Lancer le minuteur')),
        controls(),
      ]),
      section('Pomodoro', [
        const Text('25 minutes de concentration, puis 5 minutes de pause.'),
        FilledButton(onPressed: sending ? null : () => send([modePacket(4, 1500)], label: 'Pomodoro'), child: const Text('Démarrer Pomodoro')),
        controls(),
      ]),
      section('Animations', [
        DropdownButton<int>(value: animation, items: const [
          DropdownMenuItem(value: 5, child: Text('Cœur')), DropdownMenuItem(value: 6, child: Text('Étoiles')),
          DropdownMenuItem(value: 7, child: Text('Pluie')), DropdownMenuItem(value: 8, child: Text('Flèche')),
          DropdownMenuItem(value: 9, child: Text('Surprise')),
        ], onChanged: (v) { if (v != null) setState(() => animation = v); }),
        FilledButton(onPressed: sending ? null : () => send([modePacket(animation)], label: 'Animation'), child: const Text('Afficher l’animation')),
      ]),
      section('Compte-tours OBD simulé', [
        Text(kIsWeb ? 'Simulation locale pour la démonstration ; aucune voiture ni Mac requis.'
            : 'Le simulateur doit tourner sur le Mac de ton collègue, sur le même Wi-Fi (port 35000). Il ne lit pas une vraie voiture.'),
        if (!kIsWeb) TextField(controller: hostInput, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'Adresse IP du Mac')),
        Row(children: [const Text('Maximum'), Expanded(child: Slider(value: maximumRpm.toDouble(), min: 1000, max: 12000, divisions: 22, label: '$maximumRpm tr/min', onChanged: (v) => setState(() => maximumRpm = (v / 500).round() * 500))) ]),
        Text('$rpm tr/min · $obdState'),
        rpmMeter(),
        FilledButton(onPressed: obdActive ? () => _stopObd() : _startObd,
            child: Text(obdActive ? 'Arrêter le simulateur'
                : kIsWeb ? 'Lancer la simulation' : 'Connecter le simulateur')),
      ]),
      section('Visualiseur audio', [
        Text(kIsWeb ? 'Barres animées simulées pour la présentation, sans accès au microphone.'
            : 'Le son est analysé localement par le microphone du téléphone. Seules les barres sont envoyées.'),
        audioMeter(),
        Text(audioState),
        FilledButton(onPressed: audioActive ? _stopAudio : _startAudio,
            child: Text(audioActive ? 'Arrêter le visualiseur'
                : kIsWeb ? 'Lancer la visualisation' : 'Activer le microphone')),
      ]),
      section('Transcription en direct', [
        Text(kIsWeb ? 'Parle en français : le navigateur transcrit les mots. Autorise le microphone si demandé.'
            : 'Parle en français : les mots reconnus défilent sur le panneau. La reconnaissance locale est privilégiée ; le service vocal du téléphone peut utiliser Internet si elle échoue.'),
        Text(speechState),
        if (transcript.isNotEmpty) Text(transcript),
        FilledButton(onPressed: speechActive ? _stopSpeech : _startSpeech,
            child: Text(speechActive ? 'Arrêter la transcription' : 'Démarrer la transcription')),
      ]),
      section('Météo de Grenoble', [
        const Text('La météo est demandée sur Internet uniquement lorsque tu touches le bouton.'),
        if (weatherState.isNotEmpty) Text(weatherState),
        FilledButton(onPressed: _weather, child: const Text('Afficher la météo actuelle')),
      ]),
      scheduleCard(0), scheduleCard(1),
    ]),
  );
}

String cleanSpeechText(String input) {
  const accents = {'À':'A','Â':'A','Ä':'A','Ç':'C','È':'E','É':'E','Ê':'E','Ë':'E',
    'Î':'I','Ï':'I','Ô':'O','Ö':'O','Ù':'U','Û':'U','Ü':'U','Ÿ':'Y'};
  final normalized = normalizeMessage(input.replaceAll('’', "'"));
  return normalized.runes.map((rune) {
    final character = String.fromCharCode(rune);
    final candidate = accents[character] ?? character;
    return candidate == ' ' || validateMessage('A$candidate') == null ? candidate : ' ';
  }).join().replaceAll(RegExp(r'\s+'), ' ').trim();
}

List<String> splitSpeechText(String text) {
  final chunks = <String>[];
  for (final word in text.split(' ')) {
    for (var start = 0; start < word.length; start += 55) {
      chunks.add(word.substring(start, (start + 55).clamp(0, word.length)));
    }
  }
  return chunks;
}

bool speechErrorNeedsRetry(String error) => const {
  'error_speech_timeout', 'error_no_match', 'error_busy',
  'error_client', 'error_server', 'error_server_disconnected',
  'error_network', 'error_network_timeout',
}.contains(error);

class _ScheduleDraft {
  int hour;
  int minute;
  final TextEditingController text;
  _ScheduleDraft({required this.hour, required this.minute, required String text}) : text = TextEditingController(text: text);
}
