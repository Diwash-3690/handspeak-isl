import 'package:flutter_test/flutter_test.dart';
import 'package:handspeak_isl/isl/isl_classifier.dart';
import 'package:handspeak_isl/isl/isl_debouncer.dart';

List<LandmarkPoint> _makeHand({
  double offsetX = 0,
  double offsetY = 0,
  double scale = 1.0,
}) {
  final pts = List<LandmarkPoint>.generate(
    21,
    (i) => LandmarkPoint(offsetX + (i % 5) * 10 * scale, offsetY + (i ~/ 5) * 15 * scale, 0),
  );
  pts[9] = LandmarkPoint(offsetX, offsetY - 50 * scale, 0);
  return pts;
}

/// Builds a synthetic hand whose `extractFingerStates` matches [t, i, m, r, p].
List<LandmarkPoint> _poseHand({
  double offsetX = 0,
  double offsetY = 0,
  bool thumb = false,
  bool index = false,
  bool middle = false,
  bool ring = false,
  bool pinky = false,
}) {
  final pts = List<LandmarkPoint>.filled(21, LandmarkPoint(offsetX, offsetY));
  pts[0] = LandmarkPoint(offsetX, offsetY); // wrist
  pts[9] = LandmarkPoint(offsetX, offsetY - 50); // middle MCP (scale = 50)
  pts[17] = LandmarkPoint(offsetX + 30, offsetY - 40); // pinky MCP

  // Thumb: compare dist(4, 17) vs dist(3, 17) * 1.15
  pts[2] = LandmarkPoint(offsetX - 20, offsetY - 20);
  pts[3] = LandmarkPoint(offsetX - 25, offsetY - 35);
  pts[4] = thumb
      ? LandmarkPoint(offsetX - 60, offsetY - 60)
      : LandmarkPoint(offsetX + 10, offsetY - 35);

  void setFinger(int mcp, int pip, int tip, double x, bool open) {
    pts[mcp] = LandmarkPoint(x, offsetY - 50);
    pts[pip] = LandmarkPoint(x, offsetY - 70);
    pts[tip] = open ? LandmarkPoint(x, offsetY - 120) : LandmarkPoint(x, offsetY - 45);
  }

  setFinger(5, 6, 8, offsetX - 15, index);
  setFinger(9, 10, 12, offsetX, middle);
  setFinger(13, 14, 16, offsetX + 15, ring);
  setFinger(17, 18, 20, offsetX + 30, pinky);
  return pts;
}

void main() {
  test('normalizeTwoHands produces fixed 126-element vector and is scale invariant', () {
    final v1 = normalizeTwoHands([_makeHand(offsetX: 10, offsetY: 20, scale: 1.0)]);
    final v2 = normalizeTwoHands([_makeHand(offsetX: 250, offsetY: 90, scale: 2.5)]);
    expect(v1.length, 126);
    for (int i = 0; i < 63; i++) {
      expect(v1[i], closeTo(v2[i], 1e-5));
    }
    for (int i = 63; i < 126; i++) {
      expect(v1[i], 0.0);
    }
  });

  test('IslClassifier matches custom 1-hand and 2-hand ISL gestures immediately', () {
    final classifier = IslClassifier();
    final twoHandSample = normalizeTwoHands([_makeHand(), _makeHand(offsetX: 80)]);
    classifier.addCustomSignSample('Namaste Custom', twoHandSample);

    final pred2 = classifier.classify([
      _makeHand(offsetX: 50, scale: 1.4),
      _makeHand(offsetX: 162, scale: 1.4),
    ]);
    expect(pred2.label, 'Namaste Custom');
    expect(pred2.source, 'custom');
    expect(pred2.handsDetected, 2);

    final oneHandSample = normalizeTwoHands([_poseHand(index: true, pinky: true)]);
    classifier.addCustomSignSample('Coffee Please', oneHandSample);
    final pred1 = classifier.classify([_poseHand(offsetX: 40, index: true, pinky: true)]);
    expect(pred1.label, 'Coffee Please');
    expect(pred1.source, 'custom');
    expect(pred1.handsDetected, 1);
  });

  test('IslClassifier recognizes single-handed ISL signs', () {
    final c = IslClassifier();
    expect(c.classify([_poseHand(thumb: true)]).label, 'YES');
    expect(c.classify([_poseHand()]).label, 'NO');
    expect(c.classify([_poseHand(index: true)]).label, 'I');
    expect(c.classify([_poseHand(index: true, middle: true)]).label, 'V');
    expect(c.classify([_poseHand(thumb: true, index: true)]).label, 'L');
    expect(c.classify([_poseHand(thumb: true, index: true, middle: true, ring: true, pinky: true)]).label, 'HELLO');
    expect(c.classify([_poseHand(index: true, middle: true, ring: true, pinky: true)]).label, 'STOP');
    expect(c.classify([_poseHand(pinky: true)]).label, 'SORRY');
    expect(c.classify([_poseHand(index: true, pinky: true)]).label, 'PLEASE');
    expect(c.classify([_poseHand(thumb: true, index: true, middle: true)]).label, 'FOOD');
    expect(c.classify([_poseHand(thumb: true, index: true, middle: true, ring: true)]).label, 'THANK YOU');
  });

  test('IslClassifier recognizes two-handed ISL signs', () {
    final c = IslClassifier();
    expect(
      c.classify([
        _poseHand(offsetX: 0, thumb: true),
        _poseHand(offsetX: 5, thumb: true),
      ]).label,
      'A',
    );
    expect(
      c.classify([
        _poseHand(offsetX: 0, thumb: true, index: true, middle: true, ring: true, pinky: true),
        _poseHand(offsetX: 10, thumb: true, index: true, middle: true, ring: true, pinky: true),
      ]).label,
      'NAMASTE',
    );
    expect(
      c.classify([
        _poseHand(offsetX: 0),
        _poseHand(offsetX: 20, thumb: true, index: true, middle: true, ring: true, pinky: true),
      ]).label,
      'HELP',
    );
    expect(
      c.classify([
        _poseHand(offsetX: 0, pinky: true),
        _poseHand(offsetX: 20, pinky: true),
      ]).label,
      'S',
    );
    expect(
      c.classify([
        _poseHand(offsetX: 0),
        _poseHand(offsetX: 20),
      ]).label,
      'G',
    );
  });

  test('IslDebouncer requires hold frames and enforces cooldown', () {
    final debouncer = IslDebouncer(holdFrames: 3, cooldown: const Duration(seconds: 2));
    final t0 = DateTime(2026, 1, 1, 12, 0, 0);

    expect(debouncer.update('NAMASTE', now: t0), isNull);
    expect(debouncer.update('NAMASTE', now: t0.add(const Duration(milliseconds: 100))), isNull);
    expect(debouncer.update('NAMASTE', now: t0.add(const Duration(milliseconds: 200))), 'NAMASTE');

    expect(debouncer.update('NAMASTE', now: t0.add(const Duration(milliseconds: 500))), isNull);
    expect(debouncer.update('NAMASTE', now: t0.add(const Duration(milliseconds: 600))), isNull);
    expect(debouncer.update('NAMASTE', now: t0.add(const Duration(milliseconds: 700))), isNull);

    expect(debouncer.update('NAMASTE', now: t0.add(const Duration(seconds: 3))), isNull);
    expect(debouncer.update('NAMASTE', now: t0.add(const Duration(seconds: 3, milliseconds: 100))), isNull);
    expect(debouncer.update('NAMASTE', now: t0.add(const Duration(seconds: 3, milliseconds: 200))), 'NAMASTE');
  });

  test('SentenceBuilder deduplicates consecutive words', () {
    final sb = SentenceBuilder();
    expect(sb.addWord('NAMASTE'), isTrue);
    expect(sb.addWord('namaste'), isFalse);
    expect(sb.addWord('HELP'), isTrue);
    expect(sb.text, 'NAMASTE HELP');
  });
}
