import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

/// Mobile Text-to-Speech and Speech-to-Text service.
class MobileSpeechService {
  final FlutterTts _tts = FlutterTts();
  final stt.SpeechToText _stt = stt.SpeechToText();

  bool _muted = false;
  bool _sttInitialized = false;

  bool get isMuted => _muted;
  bool get isListening => _stt.isListening;

  Future<void> init() async {
    await _tts.setLanguage('en-IN');
    await _tts.setSpeechRate(0.48);
    await _tts.setPitch(1.0);
  }

  void setMuted(bool muted) {
    _muted = muted;
    if (muted) {
      _tts.stop();
    }
  }

  Future<void> speak(String text) async {
    final cleaned = text.trim();
    if (cleaned.isEmpty || _muted) return;
    await _tts.stop();
    await _tts.speak(cleaned);
  }

  Future<bool> startListening({
    required void Function(String text, bool isFinal) onResult,
    required void Function(String status) onStatus,
  }) async {
    if (!_sttInitialized) {
      _sttInitialized = await _stt.initialize(
        onStatus: onStatus,
        onError: (err) => onStatus('Mic error: ${err.errorMsg}'),
      );
    }
    if (!_sttInitialized) return false;

    await _stt.listen(
      onResult: (res) => onResult(res.recognizedWords, res.finalResult),
      listenOptions: stt.SpeechListenOptions(
        localeId: 'en_IN',
        listenFor: const Duration(seconds: 60),
        pauseFor: const Duration(seconds: 6),
        partialResults: true,
      ),
    );
    return true;
  }

  Future<void> stopListening() async {
    await _stt.stop();
  }

  void dispose() {
    _tts.stop();
    _stt.stop();
  }
}
