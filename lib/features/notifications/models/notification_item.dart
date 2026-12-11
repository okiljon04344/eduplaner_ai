import 'dart:convert';
import '../../../core/l10n/app_strings.dart';
import '../../../core/utils/date_helper.dart';
import '../../assignments/models/assignment_model.dart';
import '../../school/models/school.dart';
import '../../school/models/school_notice.dart';

/// Categories displayed in the Notification Center.
enum NotificationKind {
  notice,
  change,
  deadline,
}

/// Top filter tabs on the Notification Center screen.
enum NotificationFilter {
  all,
  notice,
  change,
  deadline,
}

/// Overdue window (days) shared with `upcomingAssignmentsProvider` (`>= -7`).
const int kNotificationOverdueDays = -7;

/// Upcoming deadline window (days) shared with `urgentAssignmentsCountProvider` (`<= 3`).
const int kNotificationUpcomingDays = 3;

/// Number of calendar days read notices/changes remain visible under 「既読」.
const int kNotificationReadRetentionDays = 7;

/// Maximum age (in calendar days) for an unread notice to appear in the
/// Notification Center so newly registered students aren't flooded by old
/// announcements (all notices remain visible on the Board).
const int kNotificationUnreadNoticeMaxAgeDays = 14;

/// One document under `users/{uid}/readStates/{itemId}`.
class ReadStateEntry {
  final String id;
  final String type;
  final DateTime? readAt;

  const ReadStateEntry({
    required this.id,
    required this.type,
    required this.readAt,
  });
}

/// 32-bit unsigned multiplication that stays exact within JS's 53-bit integer
/// range so Android (Dart VM) and iPhone (Flutter Web / dart2js) produce the
/// exact same hash for every UTF-8 string.
int _mul32(int a, int b) {
  final aLo = a & 0xFFFF;
  final aHi = (a >>> 16) & 0xFFFF;
  return ((aLo * b) + (((aHi * b) & 0xFFFF) << 16)) & 0xFFFFFFFF;
}

int _fnv1a32(List<int> bytes, int offsetBasis) {
  var hash = offsetBasis;
  for (final byte in bytes) {
    hash = _mul32(hash ^ byte, 0x01000193);
  }
  return hash;
}

/// Deterministic 16-char lowercase hex hash (dual 32-bit FNV-1a over UTF-8).
String _shortHash16(String input) {
  final bytes = utf8.encode(input);
  final h1 = _fnv1a32(bytes, 0x811C9DC5);
  final h2 = _fnv1a32(bytes, 0x84222325);
  return h1.toRadixString(16).padLeft(8, '0') +
      h2.toRadixString(16).padLeft(8, '0');
}

String _sanitizeKeyPart(String raw, {required int maxLen}) {
  final cleaned = raw
      .trim()
      .replaceAll(RegExp(r'[\x00-\x1F\x7F/\\\s]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  if (cleaned.isEmpty) return 'x';
  return cleaned.length > maxLen ? cleaned.substring(0, maxLen) : cleaned;
}

/// Stable Firestore document ID in `users/{uid}/readStates` for a notice.
/// Max length: 7 + 120 = 127 chars (strictly <= 180).
String noticeReadStateId(String noticeId) =>
    'notice_${_sanitizeKeyPart(noticeId, maxLen: 120)}';

/// Stable Firestore document ID in `users/{uid}/readStates` for a schedule
/// change.
///
/// Format: `change_<date>_<period>_<atMillis>_<hash16>`
/// - Includes `at` server milliseconds so a later re-change to the same slot
///   with identical text (e.g. 休講 → 取消 → 休講) gets a new ID and becomes
///   unread again.
/// - Folds `subject` and `what` into a 16-char hex hash so arbitrarily long
///   teacher text never exceeds the 180-char Firestore rule limit and slashes
///   or control characters can never break document paths.
/// - Max length is <= 82 chars (strictly <= 180).
String changeReadStateId(SchoolChange change) {
  final datePart = _sanitizeKeyPart(change.date, maxLen: 20);
  final periodPart = _sanitizeKeyPart(change.period, maxLen: 20);
  final ms = change.at?.millisecondsSinceEpoch ?? 0;
  final digest = _shortHash16(
    '${change.date}\u0000${change.period}\u0000${change.subject}\u0000${change.what}',
  );
  return 'change_${datePart}_${periodPart}_${ms}_$digest';
}

/// Returns true when [notice] has been read and not subsequently edited.
///
/// Both `editedAt` and `readAt` are server timestamps; if `editedAt > readAt`,
/// the notice becomes unread again so students never miss corrections.
bool isNoticeRead(
  SchoolNotice notice,
  Map<String, ReadStateEntry> readStates,
) {
  final entry = readStates[noticeReadStateId(notice.id)];
  if (entry == null) return false;
  final readAt = entry.readAt;
  if (readAt == null) return true;
  final editedAt = notice.editedAt;
  if (editedAt != null && editedAt.isAfter(readAt)) return false;
  return true;
}

/// Returns true when [notice] was previously read and then corrected (`editedAt > readAt`).
bool isNoticeEditedAfterRead(
  SchoolNotice notice,
  Map<String, ReadStateEntry> readStates,
) {
  final entry = readStates[noticeReadStateId(notice.id)];
  if (entry == null) return false;
  final readAt = entry.readAt;
  final editedAt = notice.editedAt;
  if (readAt == null || editedAt == null) return false;
  return editedAt.isAfter(readAt);
}

/// Returns true when [change] has been marked read in [readStates].
bool isChangeRead(
  SchoolChange change,
  Map<String, ReadStateEntry> readStates,
) =>
    readStates.containsKey(changeReadStateId(change));

/// Returns true when a read item is still within the 7-day retention window.
bool isWithinReadRetention(DateTime? readAt, DateTime now) {
  if (readAt == null) return true;
  final ageDays = DateHelper.daysBetween(now, readAt);
  return ageDays <= kNotificationReadRetentionDays;
}

/// Returns true when an unread [notice] is recent enough to appear in the
/// Notification Center (`editedAt ?? createdAt` within
/// [kNotificationUnreadNoticeMaxAgeDays] calendar days of [now]).
bool isNoticeRecentForNotification(SchoolNotice notice, DateTime now) {
  final effectiveAt = notice.editedAt ?? notice.createdAt;
  if (effectiveAt == null) return true;
  final ageDays = DateHelper.daysBetween(now, effectiveAt);
  return ageDays <= kNotificationUnreadNoticeMaxAgeDays;
}

/// Returns true when an unread [change] is dated today or in the future
/// relative to [now] (past-dated changes are hidden from unread notifications).
bool isChangeActiveForUnread(SchoolChange change, DateTime now) {
  final changeDate = DateTime.tryParse(change.date);
  if (changeDate == null) return true;
  return DateHelper.daysBetween(changeDate, now) >= 0;
}

/// Returns true when [assignment] should appear in the Notification Center:
/// has an explicit due date, is incomplete, AND calendar day diff is in `-7..3`
/// (aligned with `DateHelper.daysBetween`).
bool isDeadlineNotification(AssignmentModel assignment, DateTime now) {
  if (!assignment.hasDueDate) return false;
  if (assignment.status == AssignmentStatus.completed) return false;
  final diff = DateHelper.daysBetween(assignment.dueDate, now);
  return diff >= kNotificationOverdueDays && diff <= kNotificationUpcomingDays;
}

/// Unified view model for one row in the Notification Center.
class AppNotificationItem {
  final String id;
  final NotificationKind kind;
  final String title;
  final String subtitle;
  final DateTime? timestamp;
  final bool isRead;
  final DateTime? readAt;
  final bool isEditedUnread;
  final bool isUrgent;
  final bool isOverdue;
  final int? daysUntilDue;
  final SchoolNotice? notice;
  final SchoolChange? change;
  final AssignmentModel? assignment;

  const AppNotificationItem({
    required this.id,
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.timestamp,
    required this.isRead,
    this.readAt,
    this.isEditedUnread = false,
    this.isUrgent = false,
    this.isOverdue = false,
    this.daysUntilDue,
    this.notice,
    this.change,
    this.assignment,
  });

  bool matchesFilter(NotificationFilter filter) => switch (filter) {
        NotificationFilter.all => true,
        NotificationFilter.notice => kind == NotificationKind.notice,
        NotificationFilter.change => kind == NotificationKind.change,
        NotificationFilter.deadline => kind == NotificationKind.deadline,
      };
}

String _resolvePeriodLabel(String periodKey, List<SchoolPeriod> periods) {
  for (final p in periods) {
    if (p.key == periodKey) return p.label;
  }
  return periodKey;
}

String _shortMonthDay(String date) {
  final parsed = DateTime.tryParse(date);
  if (parsed == null) return date;
  return '${parsed.month}/${parsed.day}';
}

int _compareNewestFirst(DateTime? a, DateTime? b) {
  if (a == null && b == null) return 0;
  if (a == null) return 1;
  if (b == null) return -1;
  return b.compareTo(a);
}

/// Builds the combined, sorted Notification Center list from the three sources.
///
/// Unread items appear first (sorted newest-first), followed by read notices
/// and changes within the 7-day retention window (sorted newest-first).
List<AppNotificationItem> buildNotificationItems({
  required Iterable<SchoolNotice> notices,
  required Iterable<SchoolChange> changes,
  required Iterable<AssignmentModel> assignments,
  required Map<String, ReadStateEntry> readStates,
  required DateTime now,
  List<SchoolPeriod> periods = const [],
}) {
  final unread = <AppNotificationItem>[];
  final read = <AppNotificationItem>[];

  for (final n in notices) {
    final readId = noticeReadStateId(n.id);
    final entry = readStates[readId];
    final readFlag = isNoticeRead(n, readStates);
    final editedUnread = isNoticeEditedAfterRead(n, readStates);
    if (readFlag) {
      if (!isWithinReadRetention(entry?.readAt, now)) continue;
    } else {
      if (!isNoticeRecentForNotification(n, now)) continue;
    }
    final metaParts = <String>[
      n.category.label,
      if (n.subject.isNotEmpty) n.subject,
      if (n.authorName.isNotEmpty)
        AppStrings.t('notice_from', {'name': n.authorName}),
    ];
    final item = AppNotificationItem(
      id: readId,
      kind: NotificationKind.notice,
      title: n.title,
      subtitle: metaParts.join(' · '),
      timestamp: n.editedAt ?? n.createdAt,
      isRead: readFlag,
      readAt: readFlag ? entry?.readAt : null,
      isEditedUnread: editedUnread,
      isUrgent: n.urgent,
      notice: n,
    );
    if (readFlag) {
      read.add(item);
    } else {
      unread.add(item);
    }
  }

  for (final c in changes) {
    final readId = changeReadStateId(c);
    final entry = readStates[readId];
    final readFlag = isChangeRead(c, readStates);
    if (readFlag) {
      if (!isWithinReadRetention(entry?.readAt, now)) continue;
    } else {
      if (!isChangeActiveForUnread(c, now)) continue;
    }
    final periodLabel = _resolvePeriodLabel(c.period, periods);
    final dateLabel = _shortMonthDay(c.date);
    final title = [c.subject, c.what].where((s) => s.trim().isNotEmpty).join(' · ');
    final subtitle = [dateLabel, periodLabel]
        .where((s) => s.trim().isNotEmpty)
        .join(' · ');
    final item = AppNotificationItem(
      id: readId,
      kind: NotificationKind.change,
      title: title.isNotEmpty ? title : c.what,
      subtitle: subtitle,
      timestamp: c.at ?? DateTime.tryParse(c.date),
      isRead: readFlag,
      readAt: readFlag ? entry?.readAt : null,
      change: c,
    );
    if (readFlag) {
      read.add(item);
    } else {
      unread.add(item);
    }
  }

  for (final a in assignments) {
    if (!isDeadlineNotification(a, now)) continue;
    final diff = DateHelper.daysBetween(a.dueDate, now);
    final subtitleParts = <String>[
      if (a.subject.isNotEmpty) a.subject,
      DateHelper.formatJapaneseDate(a.dueDate),
    ];
    unread.add(
      AppNotificationItem(
        id: 'deadline_${a.id}',
        kind: NotificationKind.deadline,
        title: a.title,
        subtitle: subtitleParts.join(' · '),
        timestamp: a.createdAt,
        isRead: false,
        isOverdue: diff < 0,
        daysUntilDue: diff,
        assignment: a,
      ),
    );
  }

  unread.sort((a, b) => _compareNewestFirst(a.timestamp, b.timestamp));
  read.sort(
    (a, b) => _compareNewestFirst(
      a.readAt ?? a.timestamp,
      b.readAt ?? b.timestamp,
    ),
  );

  return [...unread, ...read];
}
