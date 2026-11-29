import 'dart:math' as math;

/// Lightweight 3D landmark point (compatible with MediaPipe HandLandmarker output).
class LandmarkPoint {
  final double x;
  final double y;
  final double z;

  const LandmarkPoint(this.x, this.y, [this.z = 0.0]);
}

/// Classification result for an Indian Sign Language (ISL) gesture.
class IslPrediction {
  final String label;
  final double confidence;
  final String source; // "custom", "isl_rule", or "unknown"
  final int handsDetected;

  const IslPrediction({
    required this.label,
    required this.confidence,
    required this.source,
    required this.handsDetected,
  });
}

/// Normalizes a single 21-point hand into 63 translation/scale-invariant floats.
List<double> normalizeSingleHand(List<LandmarkPoint> landmarks) {
  if (landmarks.length < 21) {
    throw ArgumentError('Expected 21 landmarks, got ${landmarks.length}');
  }

  final wrist = landmarks[0];
  final midMcp = landmarks[9];
  final dx = midMcp.x - wrist.x;
  final dy = midMcp.y - wrist.y;
  final dz = midMcp.z - wrist.z;
  double scale = math.sqrt(dx * dx + dy * dy + dz * dz);
  if (scale < 1e-6) scale = 1.0;

  final out = <double>[];
  for (int i = 0; i < 21; i++) {
    final pt = landmarks[i];
    out.add((pt.x - wrist.x) / scale);
    out.add((pt.y - wrist.y) / scale);
    out.add((pt.z - wrist.z) / scale);
  }
  return out;
}

/// Normalizes up to 2 hands into a fixed 126-element vector (63 per hand, zero-padded if 1 hand).
List<double> normalizeTwoHands(List<List<LandmarkPoint>> hands) {
  final result = List<double>.filled(126, 0.0);
  final count = math.min(2, hands.length);
  for (int h = 0; h < count; h++) {
    if (hands[h].length >= 21) {
      final vec = normalizeSingleHand(hands[h]);
      for (int i = 0; i < 63; i++) {
        result[h * 63 + i] = vec[i];
      }
    }
  }
  return result;
}

double cosineSimilarity(List<double> a, List<double> b) {
  final len = math.min(a.length, b.length);
  double dot = 0.0;
  double normA = 0.0;
  double normB = 0.0;
  for (int i = 0; i < len; i++) {
    dot += a[i] * b[i];
    normA += a[i] * a[i];
    normB += b[i] * b[i];
  }
  if (normA < 1e-9 || normB < 1e-9) return 0.0;
  return dot / (math.sqrt(normA) * math.sqrt(normB));
}

bool _isZeroVector(List<double> vec, int start, int length) {
  for (int i = start; i < start + length && i < vec.length; i++) {
    if (vec[i].abs() > 1e-6) return false;
  }
  return true;
}

double _dist2D(LandmarkPoint a, LandmarkPoint b) {
  final dx = a.x - b.x;
  final dy = a.y - b.y;
  return math.sqrt(dx * dx + dy * dy);
}

/// Determines binary finger states [thumb, index, middle, ring, pinky] for one hand.
List<int> extractFingerStates(List<LandmarkPoint> lm) {
  if (lm.length < 21) return [0, 0, 0, 0, 0];

  final wrist = lm[0];
  // Thumb: compare tip (4) vs IP (3) distance from pinky MCP (17)
  final thumbOpen = _dist2D(lm[4], lm[17]) > _dist2D(lm[3], lm[17]) * 1.15 ? 1 : 0;

  // Other 4 fingers: tip farther from wrist than PIP joint
  final indexOpen = _dist2D(lm[8], wrist) > _dist2D(lm[6], wrist) * 1.05 ? 1 : 0;
  final middleOpen = _dist2D(lm[12], wrist) > _dist2D(lm[10], wrist) * 1.05 ? 1 : 0;
  final ringOpen = _dist2D(lm[16], wrist) > _dist2D(lm[14], wrist) * 1.05 ? 1 : 0;
  final pinkyOpen = _dist2D(lm[20], wrist) > _dist2D(lm[18], wrist) * 1.05 ? 1 : 0;

  return [thumbOpen, indexOpen, middleOpen, ringOpen, pinkyOpen];
}

/// Official ISL 2-Handed & 1-Handed Gesture Classifier (A-Z + Core Phrases).
class IslClassifier {
  final Map<String, List<List<double>>> customSigns;
  final double customSimilarityThreshold;

  IslClassifier({
    Map<String, List<List<double>>>? customSigns,
    this.customSimilarityThreshold = 0.88,
  }) : customSigns = customSigns ?? {};

  void setCustomSigns(Map<String, List<List<double>>> signs) {
    customSigns
      ..clear()
      ..addAll(signs);
  }

  void addCustomSignSample(String label, List<double> vec126) {
    final cleaned = label.trim();
    if (cleaned.isEmpty || vec126.length != 126) return;
    customSigns.putIfAbsent(cleaned, () => []).add(vec126);
  }

  IslPrediction classify(List<List<LandmarkPoint>> hands) {
    if (hands.isEmpty || hands[0].length < 21) {
      return const IslPrediction(
        label: 'Unknown',
        confidence: 0.0,
        source: 'unknown',
        handsDetected: 0,
      );
    }

    // 1. Check user's custom synced ISL signs first (cosine similarity on 126-D vector)
    if (customSigns.isNotEmpty) {
      final query = normalizeTwoHands(hands);
      final queryTwoHands = !_isZeroVector(query, 63, 63);
      String? bestLabel;
      double bestSim = -1.0;

      customSigns.forEach((label, samples) {
        for (final sample in samples) {
          if (sample.length != 126) continue;
          final sampleTwoHands = !_isZeroVector(sample, 63, 63);
          // Match 1-hand samples against 1-hand queries, 2-hand against 2-hand
          if (queryTwoHands != sampleTwoHands) continue;

          final sim = cosineSimilarity(query, sample);
          if (sim > bestSim) {
            bestSim = sim;
            bestLabel = label;
          }
        }
      });

      if (bestLabel != null && bestSim >= customSimilarityThreshold) {
        return IslPrediction(
          label: bestLabel!,
          confidence: bestSim.clamp(0.5, 1.0),
          source: 'custom',
          handsDetected: hands.length,
        );
      }
    }

    // 2. Two-Handed Official ISL Rules
    if (hands.length >= 2 && hands[1].length >= 21) {
      final h1 = hands[0];
      final h2 = hands[1];
      final f1 = extractFingerStates(h1);
      final f2 = extractFingerStates(h2);
      final palmScale = math.max(_dist2D(h1[0], h1[9]), 1e-4);

      final loop1 = _dist2D(h1[4], h1[8]) < palmScale * 0.5;
      final loop2 = _dist2D(h2[4], h2[8]) < palmScale * 0.5;

      // ISL 'A': Both thumbs up and thumb tips touching
      if (_eq(f1, [1, 0, 0, 0, 0]) &&
          _eq(f2, [1, 0, 0, 0, 0]) &&
          _dist2D(h1[4], h2[4]) < palmScale * 0.9) {
        return _hit('A', 0.90, 2);
      }

      // ISL 'B': Both hands form thumb-index circles side-by-side
      if (loop1 && loop2) {
        return _hit('B', 0.88, 2);
      }

      // ISL 'P': One thumb-index loop touching other hand's extended index
      if ((loop1 && _eq(f2, [0, 1, 0, 0, 0])) ||
          (loop2 && _eq(f1, [0, 1, 0, 0, 0]))) {
        return _hit('P', 0.87, 2);
      }

      // ISL 'Q': One thumb-index loop + other hand closed fist
      if ((loop1 && _eq(f2, [0, 0, 0, 0, 0])) ||
          (loop2 && _eq(f1, [0, 0, 0, 0, 0]))) {
        return _hit('Q', 0.86, 2);
      }

      // ISL 'NAMASTE' vs 'W': Both open palms
      if (_eq(f1, [1, 1, 1, 1, 1]) && _eq(f2, [1, 1, 1, 1, 1])) {
        if (_dist2D(h1[12], h2[12]) < palmScale * 0.9) {
          return _hit('NAMASTE', 0.91, 2);
        }
        return _hit('W', 0.86, 2);
      }

      // ISL 'Z': Both 4-finger flat palms angled
      if (_eq(f1, [0, 1, 1, 1, 1]) && _eq(f2, [0, 1, 1, 1, 1])) {
        return _hit('Z', 0.86, 2);
      }

      // ISL 'H': Open palm + 4-finger flat palm
      if ((_eq(f1, [1, 1, 1, 1, 1]) && _eq(f2, [0, 1, 1, 1, 1])) ||
          (_eq(f2, [1, 1, 1, 1, 1]) && _eq(f1, [0, 1, 1, 1, 1]))) {
        return _hit('H', 0.86, 2);
      }

      // ISL 'HELP': Closed fist + open palm
      if ((_eq(f1, [0, 0, 0, 0, 0]) && _eq(f2, [1, 1, 1, 1, 1])) ||
          (_eq(f2, [0, 0, 0, 0, 0]) && _eq(f1, [1, 1, 1, 1, 1]))) {
        return _hit('HELP', 0.89, 2);
      }

      // ISL 'G': Both closed fists
      if (_eq(f1, [0, 0, 0, 0, 0]) && _eq(f2, [0, 0, 0, 0, 0])) {
        return _hit('G', 0.86, 2);
      }

      // ISL 'S': Both pinky fingers extended
      if (_eq(f1, [0, 0, 0, 0, 1]) && _eq(f2, [0, 0, 0, 0, 1])) {
        return _hit('S', 0.88, 2);
      }

      // ISL 'E' vs 'X': Both index fingers extended
      if (_eq(f1, [0, 1, 0, 0, 0]) && _eq(f2, [0, 1, 0, 0, 0])) {
        if (_dist2D(h1[8], h2[8]) < palmScale * 0.65) {
          return _hit('E', 0.88, 2);
        }
        return _hit('X', 0.86, 2);
      }

      // ISL 'F' vs 'U': Both index+middle extended
      if (_eq(f1, [0, 1, 1, 0, 0]) && _eq(f2, [0, 1, 1, 0, 0])) {
        if (_dist2D(h1[6], h2[6]) < palmScale * 1.1) {
          return _hit('F', 0.87, 2);
        }
        return _hit('U', 0.86, 2);
      }

      // ISL 'D' vs 'T' vs 'K': Index [0,1,0,0,0] + L-shape [1,1,0,0,0]
      if ((_eq(f1, [0, 1, 0, 0, 0]) && _eq(f2, [1, 1, 0, 0, 0])) ||
          (_eq(f2, [0, 1, 0, 0, 0]) && _eq(f1, [1, 1, 0, 0, 0]))) {
        final idxHand = _eq(f1, [0, 1, 0, 0, 0]) ? h1 : h2;
        final otherHand = identical(idxHand, h1) ? h2 : h1;
        if (_dist2D(idxHand[8], otherHand[8]) < palmScale * 0.85) {
          return _hit('D', 0.86, 2);
        }
        if (_dist2D(idxHand[8], otherHand[5]) < palmScale * 0.95) {
          return _hit('T', 0.85, 2);
        }
        return _hit('K', 0.84, 2);
      }

      // ISL 'M': 3 fingers on open palm
      if ((_eq(f1, [0, 1, 1, 1, 0]) && _eq(f2, [1, 1, 1, 1, 1])) ||
          (_eq(f2, [0, 1, 1, 1, 0]) && _eq(f1, [1, 1, 1, 1, 1]))) {
        return _hit('M', 0.87, 2);
      }

      // ISL 'N' vs 'DOCTOR': 2 fingers on open palm
      if ((_eq(f1, [0, 1, 1, 0, 0]) && _eq(f2, [1, 1, 1, 1, 1])) ||
          (_eq(f2, [0, 1, 1, 0, 0]) && _eq(f1, [1, 1, 1, 1, 1]))) {
        final twoHand = _eq(f1, [0, 1, 1, 0, 0]) ? h1 : h2;
        final palmHand = identical(twoHand, h1) ? h2 : h1;
        if (_dist2D(twoHand[8], palmHand[0]) < palmScale * 0.9) {
          return _hit('DOCTOR', 0.87, 2);
        }
        return _hit('N', 0.87, 2);
      }

      // ISL 'J' vs 'R': Index on open palm
      if ((_eq(f1, [0, 1, 0, 0, 0]) && _eq(f2, [1, 1, 1, 1, 1])) ||
          (_eq(f2, [0, 1, 0, 0, 0]) && _eq(f1, [1, 1, 1, 1, 1]))) {
        final idxHand = _eq(f1, [0, 1, 0, 0, 0]) ? h1 : h2;
        final palmHand = identical(idxHand, h1) ? h2 : h1;
        if (_dist2D(idxHand[8], palmHand[9]) < palmScale * 0.95) {
          return _hit('R', 0.86, 2);
        }
        return _hit('J', 0.85, 2);
      }

      // ISL 'Y': Index + Call-Me shape
      if ((_eq(f1, [0, 1, 0, 0, 0]) && _eq(f2, [1, 0, 0, 0, 1])) ||
          (_eq(f2, [0, 1, 0, 0, 0]) && _eq(f1, [1, 0, 0, 0, 1]))) {
        return _hit('Y', 0.86, 2);
      }
    }

    // 3. Single-Handed ISL Rules (Alphabet + Core Phrases)
    final h1 = hands[0];
    final f1 = extractFingerStates(h1);
    final palmScale = math.max(_dist2D(h1[0], h1[9]), 1e-4);
    final thumbIdxDist = _dist2D(h1[4], h1[8]);

    // 'O': Thumb tip touching index tip, other fingers curled
    if (thumbIdxDist < palmScale * 0.45 && f1[2] == 0 && f1[3] == 0) {
      return _hit('O', 0.86, hands.length);
    }

    // 'C': Thumb and index curved in a C arc (not closed O, not wide L)
    if (_eq(f1, [1, 1, 0, 0, 0]) &&
        thumbIdxDist >= palmScale * 0.45 &&
        thumbIdxDist <= palmScale * 1.05) {
      return _hit('C', 0.84, hands.length);
    }

    if (_eq(f1, [1, 0, 0, 0, 0])) {
      if (h1[4].y > h1[2].y + palmScale * 0.15) {
        return _hit('THUMBS DOWN', 0.88, hands.length);
      }
      return _hit('YES', 0.88, hands.length);
    }
    if (_eq(f1, [0, 1, 1, 0, 0])) {
      return _hit('V', 0.88, hands.length);
    }
    if (_eq(f1, [1, 1, 0, 0, 0])) {
      return _hit('L', 0.88, hands.length);
    }
    if (_eq(f1, [0, 1, 0, 0, 0])) {
      return _hit('I', 0.85, hands.length);
    }
    if (_eq(f1, [1, 1, 1, 1, 1])) {
      return _hit('HELLO', 0.85, hands.length);
    }
    if (_eq(f1, [0, 1, 1, 1, 1])) {
      return _hit('STOP', 0.85, hands.length);
    }
    if (_eq(f1, [0, 0, 0, 0, 0])) {
      return _hit('NO', 0.84, hands.length);
    }
    if (_eq(f1, [1, 1, 0, 0, 1])) {
      return _hit('I LOVE YOU', 0.88, hands.length);
    }
    if (_eq(f1, [1, 0, 0, 0, 1])) {
      return _hit('CALL ME', 0.86, hands.length);
    }
    if (_eq(f1, [0, 1, 1, 1, 0])) {
      return _hit('WATER', 0.84, hands.length);
    }
    if (_eq(f1, [1, 1, 1, 1, 0])) {
      return _hit('THANK YOU', 0.85, hands.length);
    }
    if (_eq(f1, [1, 1, 1, 0, 0])) {
      return _hit('FOOD', 0.84, hands.length);
    }
    if (_eq(f1, [0, 1, 0, 0, 1])) {
      return _hit('PLEASE', 0.84, hands.length);
    }
    if (_eq(f1, [0, 0, 0, 0, 1])) {
      return _hit('SORRY', 0.84, hands.length);
    }

    return IslPrediction(
      label: 'Unknown',
      confidence: 0.0,
      source: 'unknown',
      handsDetected: hands.length,
    );
  }

  static IslPrediction _hit(String label, double confidence, int handsDetected) {
    return IslPrediction(
      label: label,
      confidence: confidence,
      source: 'isl_rule',
      handsDetected: handsDetected,
    );
  }

  static bool _eq(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
