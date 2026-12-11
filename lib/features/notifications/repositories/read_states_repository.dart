import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import '../models/notification_item.dart';

/// One read-state write operation. When [schoolDomain] and [schoolReadTarget]
/// are both provided (students only, never teachers), the corresponding
/// `school_reads` receipt is written separately on a best-effort basis after
/// `users/{uid}/readStates` succeeds.
class ReadStateWrite {
  final String itemId;
  final String type;
  final String? schoolDomain;
  final String? schoolReadTarget;

  const ReadStateWrite({
    required this.itemId,
    required this.type,
    this.schoolDomain,
    this.schoolReadTarget,
  });
}

/// One deduplicated `school_reads` receipt payload.
class SchoolReadReceipt {
  final String docId;
  final String domain;
  final String target;
  final String uid;

  const SchoolReadReceipt({
    required this.docId,
    required this.domain,
    required this.target,
    required this.uid,
  });
}

/// Splits [items] into non-empty sublists of at most [maxPerChunk] elements.
List<List<T>> chunkList<T>(List<T> items, {required int maxPerChunk}) {
  if (items.isEmpty) return const [];
  final size = maxPerChunk <= 0 ? 1 : maxPerChunk;
  final result = <List<T>>[];
  for (var i = 0; i < items.length; i += size) {
    final end = i + size > items.length ? items.length : i + size;
    result.add(items.sublist(i, end));
  }
  return result;
}

/// Firestore persistence for `users/{uid}/readStates/{itemId}`.
class ReadStatesRepository {
  ReadStatesRepository({
    FirebaseFirestore? firestore,
    Future<void> Function(String uid, List<ReadStateWrite> chunk)?
        readStatesBatchWriter,
    Future<void> Function(List<SchoolReadReceipt> chunk)?
        schoolReadsBatchWriter,
  })  : _firestore = firestore,
        _readStatesBatchWriter = readStatesBatchWriter,
        _schoolReadsBatchWriter = schoolReadsBatchWriter;

  /// Stay comfortably below Firestore's 500-operation WriteBatch limit.
  static const int maxBatchOps = 450;

  final FirebaseFirestore? _firestore;
  final Future<void> Function(String uid, List<ReadStateWrite> chunk)?
      _readStatesBatchWriter;
  final Future<void> Function(List<SchoolReadReceipt> chunk)?
      _schoolReadsBatchWriter;

  FirebaseFirestore get _db => _firestore ?? FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> _col(String uid) =>
      _db.collection('users').doc(uid).collection('readStates');

  /// Streams all read states for [uid] in real time.
  Stream<Map<String, ReadStateEntry>> watchReadStates(String uid) async* {
    try {
      await for (final snap in _col(uid).snapshots()) {
        final entries = <String, ReadStateEntry>{};
        for (final doc in snap.docs) {
          final data = doc.data();
          final type = data['type'] as String? ?? '';
          final ts = data['readAt'];
          final readAt = ts is Timestamp ? ts.toDate() : null;
          entries[doc.id] = ReadStateEntry(
            id: doc.id,
            type: type,
            readAt: readAt,
          );
        }
        yield entries;
      }
    } catch (e, st) {
      debugPrint('watchReadStates failed: $e');
      yield* Stream<Map<String, ReadStateEntry>>.error(e, st);
    }
  }

  /// Writes a single read state (and best-effort student `school_reads` receipt).
  Future<void> markRead({
    required String uid,
    required ReadStateWrite write,
  }) =>
      markAllRead(uid: uid, writes: [write]);

  Future<void> _commitReadStatesChunk(
    String uid,
    List<ReadStateWrite> chunk,
  ) async {
    final custom = _readStatesBatchWriter;
    if (custom != null) {
      await custom(uid, chunk);
      return;
    }
    final batch = _db.batch();
    for (final w in chunk) {
      batch.set(_col(uid).doc(w.itemId), <String, dynamic>{
        'type': w.type,
        'readAt': FieldValue.serverTimestamp(),
      });
    }
    await batch.commit();
  }

  Future<void> _commitSchoolReadsChunk(List<SchoolReadReceipt> chunk) async {
    final custom = _schoolReadsBatchWriter;
    if (custom != null) {
      await custom(chunk);
      return;
    }
    final batch = _db.batch();
    for (final r in chunk) {
      batch.set(_db.collection('school_reads').doc(r.docId), <String, dynamic>{
        'domain': r.domain,
        'target': r.target,
        'uid': r.uid,
        'at': FieldValue.serverTimestamp(),
      });
    }
    await batch.commit();
  }

  /// Writes `users/{uid}/readStates` first in batches of [maxBatchOps] (450).
  /// Any failure here is rethrown so callers leave items unread and alert the
  /// user.
  ///
  /// Afterwards, writes optional student `school_reads` receipts in separate
  /// best-effort batches: a `school_reads` rejection (e.g. strict domain/target
  /// rule mismatch) is logged via `debugPrint` and never rolls back or blocks
  /// the student's own `readStates`.
  Future<void> markAllRead({
    required String uid,
    required List<ReadStateWrite> writes,
  }) async {
    if (writes.isEmpty) return;

    // Deduplicate by itemId while preserving order.
    final uniqueById = <String, ReadStateWrite>{};
    for (final w in writes) {
      if (w.itemId.isEmpty || w.itemId.length > 180) continue;
      if (w.type != 'notice' && w.type != 'change') continue;
      uniqueById[w.itemId] = w;
    }
    if (uniqueById.isEmpty) return;

    final readStateWrites = uniqueById.values.toList(growable: false);

    // Phase 1: Student's own readStates (strict; rethrow on failure).
    try {
      for (final chunk in chunkList(readStateWrites, maxPerChunk: maxBatchOps)) {
        await _commitReadStatesChunk(uid, chunk);
      }
    } catch (e) {
      debugPrint('markAllRead readStates failed: $e');
      rethrow;
    }

    // Phase 2: Teacher-facing school_reads receipts (best-effort; never fail
    // the caller if rejected).
    final receipts = <SchoolReadReceipt>[];
    final seenSchoolReadIds = <String>{};
    for (final w in readStateWrites) {
      final domain = w.schoolDomain;
      final target = w.schoolReadTarget;
      if (domain != null &&
          domain.isNotEmpty &&
          target != null &&
          target.isNotEmpty) {
        final docId = '${domain}_${target}_$uid';
        if (seenSchoolReadIds.add(docId)) {
          receipts.add(
            SchoolReadReceipt(
              docId: docId,
              domain: domain,
              target: target,
              uid: uid,
            ),
          );
        }
      }
    }

    for (final chunk in chunkList(receipts, maxPerChunk: maxBatchOps)) {
      try {
        await _commitSchoolReadsChunk(chunk);
      } catch (e) {
        debugPrint('markAllRead school_reads failed (ignored): $e');
      }
    }
  }
}
