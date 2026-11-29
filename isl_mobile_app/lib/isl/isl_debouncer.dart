/// Temporal debouncer requiring a stable hold before triggering a sign.
class IslDebouncer {
  final int holdFrames;
  final Duration cooldown;

  String? _candidate;
  int _holdCount = 0;
  String? _lastTriggered;
  DateTime? _lastTriggeredAt;

  IslDebouncer({
    this.holdFrames = 8,
    this.cooldown = const Duration(milliseconds: 2200),
  });

  double get progress => (_holdCount / holdFrames).clamp(0.0, 1.0);

  void reset() {
    _candidate = null;
    _holdCount = 0;
  }

  String? update(String label, {DateTime? now}) {
    if (label.isEmpty || label == 'Unknown') {
      reset();
      return null;
    }

    final current = now ?? DateTime.now();

    if (_lastTriggered == label &&
        _lastTriggeredAt != null &&
        current.difference(_lastTriggeredAt!) < cooldown) {
      _holdCount = 0;
      return null;
    }

    if (label == _candidate) {
      _holdCount += 1;
    } else {
      _candidate = label;
      _holdCount = 1;
    }

    if (_holdCount < holdFrames) {
      return null;
    }

    _lastTriggered = label;
    _lastTriggeredAt = current;
    _holdCount = 0;
    return label;
  }
}

/// Accumulates recognized ISL signs into a spoken sentence.
class SentenceBuilder {
  final int maxWords;
  final List<String> _words = [];

  SentenceBuilder({this.maxWords = 30});

  List<String> get words => List.unmodifiable(_words);

  bool addWord(String word, {bool allowRepeat = false}) {
    final cleaned = word.trim();
    if (cleaned.isEmpty) return false;
    if (!allowRepeat &&
        _words.isNotEmpty &&
        _words.last.toLowerCase() == cleaned.toLowerCase()) {
      return false;
    }
    if (_words.length >= maxWords) {
      _words.removeAt(0);
    }
    _words.add(cleaned);
    return true;
  }

  String? popWord() => _words.isEmpty ? null : _words.removeLast();

  void clear() => _words.clear();

  String get text => _words.join(' ');
}
