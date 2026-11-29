import 'package:cloud_firestore/cloud_firestore.dart';

/// Persists per-user conversation transcripts and custom ISL gesture samples in Cloud Firestore.
class FirestoreService {
  final FirebaseFirestore _db = FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> _userMessages(String uid) =>
      _db.collection('users').doc(uid).collection('messages');

  CollectionReference<Map<String, dynamic>> _userCustomSigns(String uid) =>
      _db.collection('users').doc(uid).collection('custom_isl_signs');

  Future<void> saveUserProfile({
    required String uid,
    required String email,
    required String displayName,
  }) async {
    await _db.collection('users').doc(uid).set({
      'email': email,
      'displayName': displayName,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> logMessage({
    required String uid,
    required String speaker, // "SIGN", "VOICE", "QUICK"
    required String text,
  }) async {
    await _userMessages(uid).add({
      'speaker': speaker,
      'text': text,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> streamRecentMessages(String uid) {
    return _userMessages(uid)
        .orderBy('createdAt', descending: true)
        .limit(50)
        .snapshots();
  }

  Future<void> saveCustomSignSample({
    required String uid,
    required String label,
    required List<double> normalizedLandmarks126,
  }) async {
    await _userCustomSigns(uid).add({
      'label': label.trim(),
      'features': normalizedLandmarks126,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  Future<Map<String, List<List<double>>>> fetchCustomSigns(String uid) async {
    final snap = await _userCustomSigns(uid).get();
    final Map<String, List<List<double>>> result = {};
    for (final doc in snap.docs) {
      final data = doc.data();
      final label = (data['label'] as String?) ?? '';
      final rawFeatures = data['features'] as List<dynamic>?;
      if (label.isNotEmpty && rawFeatures != null) {
        final vec = rawFeatures.map((e) => (e as num).toDouble()).toList();
        result.putIfAbsent(label, () => []).add(vec);
      }
    }
    return result;
  }
}
