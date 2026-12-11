import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/providers/clock_provider.dart';
import '../../assignments/models/assignment_model.dart';
import '../../assignments/providers/assignments_provider.dart';
import '../../auth/providers/auth_provider.dart';
import '../../school/models/school.dart';
import '../../school/models/school_notice.dart';
import '../../school/school_providers.dart';
import '../../school/school_repository.dart';
import '../models/notification_item.dart';
import '../repositories/read_states_repository.dart';

/// Legacy SharedPreferences keys migrated once into `users/{uid}/readStates`.
const String kLegacySeenNoticeIdsKey = 'seen_notice_ids';
const String kLegacyChangesSeenAtKey = 'school_changes_seen_at';
const String kReadStatesMigratedPrefix = 'read_states_migrated_v1_';

/// Active category filter on the Notification Center screen.
final notificationFilterProvider =
    StateProvider.autoDispose<NotificationFilter>(
  (_) => NotificationFilter.all,
);

/// Streams the current user's `users/{uid}/readStates` map from Firestore.
final readStatesProvider =
    StreamProvider.autoDispose<Map<String, ReadStateEntry>>((ref) {
  final uid = ref.watch(currentUserProvider)?.uid;
  if (uid == null) return Stream.value(const {});
  return ref.watch(readStatesRepositoryProvider).watchReadStates(uid);
});

/// Guards against concurrent duplicate migration attempts for the same uid
/// within a single app session.
final _inFlightMigrations = <String>{};

/// Pure migration routine: copies legacy device-local read states
/// (`seen_notice_ids` and `school_changes_seen_at`) into
/// `users/{uid}/readStates` once per user, then persists a completion flag.
///
/// Failures are logged and swallowed so the app keeps working and retries on
/// the next launch.
Future<void> migrateLegacyReadStates({
  required String uid,
  required ReadStatesRepository repository,
  required Map<String, ReadStateEntry> existingReadStates,
  required List<SchoolChange> changes,
  SharedPreferences? prefsOverride,
}) async {
  final flagKey = '$kReadStatesMigratedPrefix$uid';
  if (_inFlightMigrations.contains(uid)) return;
  _inFlightMigrations.add(uid);
  try {
    final prefs = prefsOverride ?? await SharedPreferences.getInstance();
    if (prefs.getBool(flagKey) == true) return;

    final writes = <ReadStateWrite>[];
    final legacyNoticeIds =
        prefs.getStringList(kLegacySeenNoticeIdsKey) ?? const <String>[];
    for (final rawId in legacyNoticeIds) {
      if (rawId.trim().isEmpty) continue;
      final itemId = noticeReadStateId(rawId);
      if (!existingReadStates.containsKey(itemId)) {
        writes.add(ReadStateWrite(itemId: itemId, type: 'notice'));
      }
    }

    final legacySeenAtMs = prefs.getInt(kLegacyChangesSeenAtKey) ?? 0;
    if (legacySeenAtMs > 0) {
      for (final c in changes) {
        final atMs = c.at?.millisecondsSinceEpoch;
        if (atMs != null && atMs <= legacySeenAtMs) {
          final itemId = changeReadStateId(c);
          if (!existingReadStates.containsKey(itemId)) {
            writes.add(ReadStateWrite(itemId: itemId, type: 'change'));
          }
        }
      }
    }

    if (writes.isNotEmpty) {
      await repository.markAllRead(uid: uid, writes: writes);
    }
    await prefs.setBool(flagKey, true);
  } catch (e) {
    debugPrint('Legacy readStates migration skipped (will retry): $e');
  } finally {
    _inFlightMigrations.remove(uid);
  }
}

/// Triggers the one-time legacy local-to-Firestore migration once the user's
/// readStates and (when school-linked) schedule changes have loaded.
final readStatesMigrationProvider = Provider.autoDispose<void>((ref) {
  final uid = ref.watch(currentUserProvider)?.uid;
  if (uid == null) return;

  final readStatesAsync = ref.watch(readStatesProvider);
  if (!readStatesAsync.hasValue) return;
  final existing = readStatesAsync.valueOrNull ?? const <String, ReadStateEntry>{};

  final cls = ref.watch(schoolClassProvider);
  final schoolInfoAsync = ref.watch(schoolInfoProvider);
  if (schoolInfoAsync.isLoading && !schoolInfoAsync.hasValue) return;

  final List<SchoolChange> changes;
  if (cls != null) {
    final changesAsync = ref.watch(schoolChangesProvider);
    if (changesAsync.isLoading && !changesAsync.hasValue) return;
    changes = changesAsync.valueOrNull ?? const <SchoolChange>[];
  } else {
    changes = const <SchoolChange>[];
  }

  final repo = ref.read(readStatesRepositoryProvider);
  unawaited(
    migrateLegacyReadStates(
      uid: uid,
      repository: repo,
      existingReadStates: existing,
      changes: changes,
    ),
  );
});

/// Real-time combined notification list (unread notices + unread changes +
/// upcoming/recently-overdue incomplete deadlines, followed by read items
/// within 7 days).
final notificationsStreamProvider =
    StreamProvider.autoDispose<List<AppNotificationItem>>((ref) {
  final readStatesAsync = ref.watch(readStatesProvider);
  final assignmentsAsync = ref.watch(assignmentsStreamProvider);
  final changesAsync = ref.watch(schoolChangesProvider);
  final noticesAsync = ref.watch(schoolNoticesProvider);
  final cls = ref.watch(schoolClassProvider);
  final periods =
      ref.watch(schoolInfoProvider).valueOrNull?.periods ?? const <SchoolPeriod>[];
  final today = ref.watch(todayProvider).valueOrNull ?? DateTime.now();

  ref.watch(readStatesMigrationProvider);

  if (readStatesAsync.hasError) {
    return Stream<List<AppNotificationItem>>.error(
      readStatesAsync.error ?? Exception('Failed to load read states'),
      readStatesAsync.stackTrace ?? StackTrace.current,
    );
  }
  if (readStatesAsync.isLoading && !readStatesAsync.hasValue) {
    return const Stream<List<AppNotificationItem>>.empty();
  }

  final readStates = readStatesAsync.valueOrNull ?? const <String, ReadStateEntry>{};
  final notices = cls == null
      ? const <SchoolNotice>[]
      : (noticesAsync.valueOrNull ?? const <SchoolNotice>[])
          .where((n) => n.appliesTo(cls.grade, cls.course))
          .toList();
  final changes = cls == null
      ? const <SchoolChange>[]
      : (changesAsync.valueOrNull ?? const <SchoolChange>[]);
  final assignments =
      assignmentsAsync.valueOrNull ?? const <AssignmentModel>[];

  final items = buildNotificationItems(
    notices: notices,
    changes: changes,
    assignments: assignments,
    readStates: readStates,
    now: today,
    periods: periods,
  );
  return Stream<List<AppNotificationItem>>.value(items);
});

/// Unread notification count derived strictly from [notificationsStreamProvider]
/// (never stored separately).
final unreadNotificationCountProvider = Provider.autoDispose<int>((ref) {
  final items = ref.watch(notificationsStreamProvider).valueOrNull ??
      const <AppNotificationItem>[];
  return items.where((item) => !item.isRead).length;
});

/// Builds a [ReadStateWrite] for [notice], attaching a student `school_reads`
/// target only when the caller is a student (never for teachers/admins).
ReadStateWrite buildNoticeReadWrite(WidgetRef ref, SchoolNotice notice) {
  final domain = ref.read(schoolDomainProvider);
  final isTeacher = ref.read(schoolRoleProvider).teacher;
  return ReadStateWrite(
    itemId: noticeReadStateId(notice.id),
    type: 'notice',
    schoolDomain: (!isTeacher && domain != null) ? domain : null,
    schoolReadTarget:
        (!isTeacher && domain != null) ? SchoolRepository.noticeReadTarget(notice.id) : null,
  );
}

/// Builds a [ReadStateWrite] for [change], attaching a student `school_reads`
/// target only when the caller is a student (never for teachers/admins).
ReadStateWrite buildChangeReadWrite(WidgetRef ref, SchoolChange change) {
  final domain = ref.read(schoolDomainProvider);
  final cls = ref.read(schoolClassProvider);
  final isTeacher = ref.read(schoolRoleProvider).teacher;
  final includeSchoolRead = !isTeacher && domain != null && cls != null;
  return ReadStateWrite(
    itemId: changeReadStateId(change),
    type: 'change',
    schoolDomain: includeSchoolRead ? domain : null,
    schoolReadTarget: includeSchoolRead
        ? SchoolRepository.readTarget(
            cls.grade,
            cls.course,
            change.date,
            change.period,
          )
        : null,
  );
}

/// Marks a single notice read in `users/{uid}/readStates` (plus `school_reads`
/// for students). Returns true on success, false on write error (leaving the
/// item unread).
Future<bool> markNoticeReadInFirestore(WidgetRef ref, SchoolNotice notice) async {
  final uid = ref.read(currentUserProvider)?.uid;
  if (uid == null) return false;
  try {
    final write = buildNoticeReadWrite(ref, notice);
    await ref.read(readStatesRepositoryProvider).markRead(uid: uid, write: write);
    return true;
  } catch (e) {
    debugPrint('markNoticeReadInFirestore failed: $e');
    return false;
  }
}

/// Marks one or more schedule changes read in `users/{uid}/readStates` (plus
/// `school_reads` for students). Returns true on success, false on write error.
Future<bool> markChangesReadInFirestore(
  WidgetRef ref,
  Iterable<SchoolChange> changes,
) async {
  final uid = ref.read(currentUserProvider)?.uid;
  if (uid == null) return false;
  final writes = [for (final c in changes) buildChangeReadWrite(ref, c)];
  if (writes.isEmpty) return true;
  try {
    await ref.read(readStatesRepositoryProvider).markAllRead(uid: uid, writes: writes);
    return true;
  } catch (e) {
    debugPrint('markChangesReadInFirestore failed: $e');
    return false;
  }
}

/// Marks all unread notices and schedule changes in [items] read (deadlines
/// are intentionally skipped). Returns true on success, false on write error.
Future<bool> markAllNotificationsRead(
  WidgetRef ref,
  Iterable<AppNotificationItem> items,
) async {
  final uid = ref.read(currentUserProvider)?.uid;
  if (uid == null) return false;
  final writes = <ReadStateWrite>[];
  for (final item in items) {
    if (item.isRead) continue;
    final notice = item.notice;
    final change = item.change;
    if (item.kind == NotificationKind.notice && notice != null) {
      writes.add(buildNoticeReadWrite(ref, notice));
    } else if (item.kind == NotificationKind.change && change != null) {
      writes.add(buildChangeReadWrite(ref, change));
    }
  }
  if (writes.isEmpty) return true;
  try {
    await ref.read(readStatesRepositoryProvider).markAllRead(uid: uid, writes: writes);
    return true;
  } catch (e) {
    debugPrint('markAllNotificationsRead failed: $e');
    return false;
  }
}
