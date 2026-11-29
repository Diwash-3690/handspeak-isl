import 'package:camera/camera.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:hand_landmarker/hand_landmarker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../isl/isl_classifier.dart';
import '../isl/isl_debouncer.dart';
import '../services/auth_service.dart';
import '../services/firestore_service.dart';
import '../services/speech_service.dart';
import 'dictionary_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final IslClassifier _classifier = IslClassifier();
  final IslDebouncer _debouncer = IslDebouncer();
  final SentenceBuilder _sentenceBuilder = SentenceBuilder();
  final MobileSpeechService _speech = MobileSpeechService();
  final TextEditingController _customSignCtrl = TextEditingController();

  CameraController? _cameraController;
  HandLandmarkerPlugin? _handPlugin;
  bool _cameraReady = false;
  bool _isDetecting = false;
  bool _autoSpeak = true;
  bool _muted = false;

  String _detectedLabel = '—';
  String _detectedSource = '';
  int _handsCount = 0;
  double _holdProgress = 0.0;
  List<List<LandmarkPoint>> _latestHands = [];
  String _sttStatus = '';

  static const _quickPhrases = [
    'I need help',
    'Water please',
    'Call a doctor',
    'Yes',
    'No',
    'Thank you',
  ];

  @override
  void initState() {
    super.initState();
    _speech.init();
    _loadUserCustomSigns();
  }

  Future<void> _loadUserCustomSigns() async {
    final uid = context.read<AuthService>().currentUser?.uid;
    if (uid == null) return;
    final signs = await context.read<FirestoreService>().fetchCustomSigns(uid);
    _classifier.setCustomSigns(signs);
  }

  Future<void> _toggleCamera() async {
    if (_cameraReady) {
      await _stopCamera();
      return;
    }

    final camPerm = await Permission.camera.request();
    if (!camPerm.isGranted) {
      _showSnack('Camera permission is required for ISL recognition.');
      return;
    }

    final cameras = await availableCameras();
    if (cameras.isEmpty) {
      _showSnack('No camera found on this device.');
      return;
    }

    final selected = cameras.firstWhere(
      (c) => c.lensDirection == CameraLensDirection.front,
      orElse: () => cameras.first,
    );

    _handPlugin ??= HandLandmarkerPlugin.create(
      numHands: 2,
      minHandDetectionConfidence: 0.6,
      delegate: HandLandmarkerDelegate.gpu,
    );

    final controller = CameraController(
      selected,
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.yuv420,
    );
    await controller.initialize();
    await controller.startImageStream(_processCameraImage);

    if (mounted) {
      setState(() {
        _cameraController = controller;
        _cameraReady = true;
      });
    }
  }

  Future<void> _stopCamera() async {
    await _cameraController?.stopImageStream();
    await _cameraController?.dispose();
    _cameraController = null;
    _debouncer.reset();
    if (mounted) {
      setState(() {
        _cameraReady = false;
        _detectedLabel = '—';
        _handsCount = 0;
        _holdProgress = 0.0;
        _latestHands = [];
      });
    }
  }

  Future<void> _processCameraImage(CameraImage image) async {
    if (_isDetecting || _handPlugin == null || _cameraController == null) return;
    _isDetecting = true;

    try {
      final sensorOrientation = _cameraController!.description.sensorOrientation;
      final detectedHands = _handPlugin!.detect(image, sensorOrientation);

      final converted = detectedHands
          .map(
            (hand) => hand.landmarks
                .map((lm) => LandmarkPoint(lm.x, lm.y, lm.z))
                .toList(),
          )
          .toList();

      _latestHands = converted;
      final pred = _classifier.classify(converted);
      final triggered = _debouncer.update(pred.label);

      if (mounted) {
        setState(() {
          _handsCount = pred.handsDetected;
          _detectedLabel = pred.label;
          _detectedSource = pred.source;
          _holdProgress = _debouncer.progress;
        });
      }

      if (triggered != null) {
        await _onConfirmedSign(triggered);
      }
    } catch (_) {
      // Ignore transient frame errors
    } finally {
      _isDetecting = false;
    }
  }

  Future<void> _onConfirmedSign(String label) async {
    _sentenceBuilder.addWord(label);
    if (mounted) setState(() {});

    if (_autoSpeak && !_muted) {
      await _speech.speak(label);
    }

    final uid = context.read<AuthService>().currentUser?.uid;
    if (uid != null) {
      await context.read<FirestoreService>().logMessage(
            uid: uid,
            speaker: 'SIGN',
            text: label,
          );
    }
  }

  Future<void> _saveCustomSign() async {
    final label = _customSignCtrl.text.trim();
    if (label.isEmpty) {
      _showSnack('Enter a sign name first.');
      return;
    }
    if (_latestHands.isEmpty) {
      _showSnack('Show your hand(s) clearly in the camera first.');
      return;
    }

    final vec126 = normalizeTwoHands(_latestHands);
    // Register in memory immediately so it recognizes & speaks right away
    _classifier.addCustomSignSample(label, vec126);
    _debouncer.reset();
    _customSignCtrl.clear();
    if (mounted) setState(() {});

    final uid = context.read<AuthService>().currentUser?.uid;
    if (uid != null) {
      try {
        await context.read<FirestoreService>().saveCustomSignSample(
              uid: uid,
              label: label,
              normalizedLandmarks126: vec126,
            );
      } catch (_) {
        _showSnack('Saved "$label" locally (cloud sync will retry when online).');
        return;
      }
    }
    _showSnack('Saved custom sign "$label"! Show it again to hear it spoken.');
  }

  Future<void> _toggleSpeechToText() async {
    if (_speech.isListening) {
      await _speech.stopListening();
      if (mounted) setState(() => _sttStatus = '');
      return;
    }

    final micPerm = await Permission.microphone.request();
    if (!micPerm.isGranted) {
      _showSnack('Microphone permission is required for Speech-to-Text.');
      return;
    }

    final started = await _speech.startListening(
      onStatus: (status) {
        if (mounted) setState(() => _sttStatus = status);
      },
      onResult: (words, isFinal) async {
        if (isFinal && words.trim().isNotEmpty) {
          final uid = context.read<AuthService>().currentUser?.uid;
          if (uid != null) {
            await context.read<FirestoreService>().logMessage(
                  uid: uid,
                  speaker: 'VOICE',
                  text: words.trim(),
                );
          }
          if (mounted) setState(() => _sttStatus = '');
        }
      },
    );

    if (!started) {
      _showSnack('Speech recognition unavailable on this device.');
    }
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  void dispose() {
    _cameraController?.dispose();
    _handPlugin?.dispose();
    _speech.dispose();
    _customSignCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final uid = auth.currentUser?.uid;
    final userName = auth.currentUser?.displayName ?? auth.currentUser?.email ?? 'User';

    return Scaffold(
      appBar: AppBar(
        title: Text('HandSpeak ISL • $userName', overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Official ISL Dictionary',
            icon: const Icon(Icons.menu_book_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const IslDictionaryScreen()),
            ),
          ),
          IconButton(
            tooltip: _muted ? 'Unmute TTS' : 'Mute TTS',
            icon: Icon(_muted ? Icons.volume_off : Icons.volume_up),
            onPressed: () {
              setState(() => _muted = !_muted);
              _speech.setMuted(_muted);
            },
          ),
          IconButton(
            tooltip: 'Sign Out',
            icon: const Icon(Icons.logout),
            onPressed: () async {
              await _stopCamera();
              await auth.signOut();
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // 1. Live Camera Preview + ISL HUD
          AspectRatio(
            aspectRatio: 4 / 3,
            child: Container(
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              decoration: BoxDecoration(
                color: Colors.black,
                borderRadius: BorderRadius.circular(14),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (_cameraReady && _cameraController != null)
                    CameraPreview(_cameraController!)
                  else
                    const Center(
                      child: Text(
                        'Tap "Start ISL Camera" below to begin',
                        style: TextStyle(color: Colors.white70, fontSize: 16),
                      ),
                    ),
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 10,
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.72),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'ISL: $_detectedLabel  (${_handsCount}H • $_detectedSource)',
                            style: const TextStyle(
                              color: Colors.tealAccent,
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                          ),
                          const SizedBox(height: 6),
                          LinearProgressIndicator(value: _holdProgress),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // 2. Camera + Speech + Custom Sign Controls
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _toggleCamera,
                    icon: Icon(_cameraReady ? Icons.videocam_off : Icons.videocam),
                    label: Text(_cameraReady ? 'Stop Camera' : 'Start ISL Camera'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: _toggleSpeechToText,
                    icon: Icon(_speech.isListening ? Icons.mic_off : Icons.mic),
                    label: Text(_sttStatus.isEmpty ? 'Voice → Text' : _sttStatus),
                  ),
                ),
              ],
            ),
          ),

          // Custom ISL Sign Recorder
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _customSignCtrl,
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: 'Save custom ISL sign name...',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: _saveCustomSign,
                  child: const Text('Save Sign'),
                ),
              ],
            ),
          ),

          // 3. Sentence Builder Bar
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _sentenceBuilder.text.isEmpty
                        ? 'Sentence buffer...'
                        : _sentenceBuilder.text,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                  ),
                ),
                IconButton(
                  tooltip: 'Speak Sentence',
                  icon: const Icon(Icons.play_arrow),
                  onPressed: () => _speech.speak(_sentenceBuilder.text),
                ),
                IconButton(
                  tooltip: 'Undo',
                  icon: const Icon(Icons.backspace_outlined),
                  onPressed: () => setState(() => _sentenceBuilder.popWord()),
                ),
                IconButton(
                  tooltip: 'Clear',
                  icon: const Icon(Icons.clear),
                  onPressed: () => setState(() => _sentenceBuilder.clear()),
                ),
              ],
            ),
          ),

          // 4. Quick Phrases
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: _quickPhrases.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (context, idx) {
                final phrase = _quickPhrases[idx];
                return ActionChip(
                  label: Text(phrase),
                  onPressed: () async {
                    await _speech.speak(phrase);
                    if (uid != null) {
                      await context.read<FirestoreService>().logMessage(
                            uid: uid,
                            speaker: 'QUICK',
                            text: phrase,
                          );
                    }
                  },
                );
              },
            ),
          ),

          // 5. Two-Way Firestore Conversation History
          Expanded(
            child: uid == null
                ? const SizedBox.shrink()
                : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: context.read<FirestoreService>().streamRecentMessages(uid),
                    builder: (context, snapshot) {
                      if (!snapshot.hasData) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      final docs = snapshot.data!.docs;
                      if (docs.isEmpty) {
                        return const Center(
                          child: Text('No messages yet. Sign or speak to start.'),
                        );
                      }
                      return ListView.builder(
                        reverse: true,
                        padding: const EdgeInsets.all(12),
                        itemCount: docs.length,
                        itemBuilder: (context, idx) {
                          final data = docs[idx].data();
                          final speaker = data['speaker'] ?? 'SIGN';
                          final text = data['text'] ?? '';
                          final isVoice = speaker == 'VOICE';
                          return Align(
                            alignment: isVoice
                                ? Alignment.centerLeft
                                : Alignment.centerRight,
                            child: Container(
                              margin: const EdgeInsets.symmetric(vertical: 3),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: isVoice
                                    ? Colors.blueGrey.shade800
                                    : Colors.teal.shade800,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text('[$speaker] $text'),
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
