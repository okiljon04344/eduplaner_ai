import 'dart:async';
import 'package:edu_planner_ai/core/l10n/app_strings.dart';
import 'package:edu_planner_ai/core/providers/app_providers.dart';
import 'package:edu_planner_ai/core/providers/clock_provider.dart';
import 'package:edu_planner_ai/core/theme/app_colors.dart';
import 'package:edu_planner_ai/features/assignments/models/assignment_model.dart';
import 'package:edu_planner_ai/features/assignments/providers/assignments_provider.dart';
import 'package:edu_planner_ai/features/auth/providers/auth_provider.dart';
import 'package:edu_planner_ai/features/notifications/models/notification_item.dart';
import 'package:edu_planner_ai/features/notifications/providers/notifications_provider.dart';
import 'package:edu_planner_ai/features/notifications/repositories/read_states_repository.dart';
import 'package:edu_planner_ai/features/notifications/screens/notifications_screen.dart';
import 'package:edu_planner_ai/features/school/models/school.dart';
import 'package:edu_planner_ai/features/school/models/school_notice.dart';
import 'package:edu_planner_ai/features/school/school_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toastification/toastification.dart';
import '../../support/fakes.dart';

class _FakeReadStatesRepository extends ReadStatesRepository {
  final _ctrl = StreamController<Map<String, ReadStateEntry>>.broadcast();
  final Map<String, ReadStateEntry> store;
  final List<List<ReadStateWrite>> recordedCalls = [];
  bool failNextWrite = false;
  DateTime writeTimestamp;

  _FakeReadStatesRepository({
    Map<String, ReadStateEntry>? initial,
    DateTime? writeTimestamp,
  })  : store = Map.of(initial ?? const {}),
        writeTimestamp = writeTimestamp ?? DateTime(2026, 12, 3, 12, 0);

  @override
  Stream<Map<String, ReadStateEntry>> watchReadStates(String uid) async* {
    yield Map.of(store);
    yield* _ctrl.stream;
  }

  @override
  Future<void> markAllRead({
    required String uid,
    required List<ReadStateWrite> writes,
  }) async {
    recordedCalls.add(List.of(writes));
    if (failNextWrite) {
      throw Exception('Simulated Firestore write failure');
    }
    for (final w in writes) {
      store[w.itemId] = ReadStateEntry(
        id: w.itemId,
        type: w.type,
        readAt: writeTimestamp,
      );
    }
    _ctrl.add(Map.of(store));
  }

  void dispose() => _ctrl.close();
}

void main() {
  setUpAll(() => initializeDateFormatting('ja'));
  setUp(() {
    AppColors.applyBrightness(Brightness.dark);
    SharedPreferences.setMockInitialValues({});
  });

  group('notification_item pure logic', () {
    final now = DateTime(2026, 12, 3, 10, 0);

    test('editedAt > readAt turns a previously read notice back to unread with edited flag', () {
      final readAt = DateTime(2026, 12, 2, 9, 0);
      final notice = SchoolNotice(
        id: 'n1',
        grade: 1,
        course: 'IT',
        title: '集合時間の変更',
        createdAt: DateTime(2026, 12, 2, 8, 0),
        editedAt: DateTime(2026, 12, 3, 8, 30),
      );
      final readStates = {
        noticeReadStateId('n1'): ReadStateEntry(
          id: noticeReadStateId('n1'),
          type: 'notice',
          readAt: readAt,
        ),
      };

      expect(isNoticeRead(notice, readStates), isFalse);
      expect(isNoticeEditedAfterRead(notice, readStates), isTrue);

      // Re-reading after editedAt marks it read again.
      final updatedStates = {
        noticeReadStateId('n1'): ReadStateEntry(
          id: noticeReadStateId('n1'),
          type: 'notice',
          readAt: DateTime(2026, 12, 3, 9, 0),
        ),
      };
      expect(isNoticeRead(notice, updatedStates), isTrue);
      expect(isNoticeEditedAfterRead(notice, updatedStates), isFalse);
    });

    test('isDeadlineNotification keeps 0..3 and -1..-7 incomplete; drops -8, +4, and completed', () {
      expect(isDeadlineNotification(buildAssignment(id: 'd3', dueDate: DateTime(2026, 12, 6)), now), isTrue);
      expect(isDeadlineNotification(buildAssignment(id: 'd0', dueDate: DateTime(2026, 12, 3)), now), isTrue);
      expect(isDeadlineNotification(buildAssignment(id: 'dm1', dueDate: DateTime(2026, 12, 2)), now), isTrue);
      expect(isDeadlineNotification(buildAssignment(id: 'dm7', dueDate: DateTime(2026, 11, 26)), now), isTrue);

      expect(isDeadlineNotification(buildAssignment(id: 'dm8', dueDate: DateTime(2026, 11, 25)), now), isFalse);
      expect(isDeadlineNotification(buildAssignment(id: 'd4', dueDate: DateTime(2026, 12, 7)), now), isFalse);
      expect(
        isDeadlineNotification(
          buildAssignment(
            id: 'done',
            dueDate: DateTime(2026, 12, 3),
            status: AssignmentStatus.completed,
          ),
          now,
        ),
        isFalse,
      );
      expect(
        isDeadlineNotification(
          buildAssignment(
            id: 'noDue',
            dueDate: DateTime(2026, 12, 3),
            hasDueDate: false,
          ),
          now,
        ),
        isFalse,
      );
    });

    test('changeReadStateId stays <= 180 chars and sanitizes slashes/whitespace for long text', () {
      final longSubject = 'プログラミング基礎演習/応用/${List.filled(120, 'あ').join()}';
      final longWhat = '休講のお知らせ / 詳細案内: ${List.filled(200, '課題提出と補講日程について').join()}';
      final change = SchoolChange(
        date: '2026/12/04',
        period: '1・2 / 特別',
        subject: longSubject,
        what: longWhat,
        at: DateTime(2026, 12, 3, 9, 30),
      );

      final id = changeReadStateId(change);
      expect(id.length, lessThanOrEqualTo(180));
      expect(id.contains('/'), isFalse);
      expect(id.contains(RegExp(r'\s')), isFalse);
      expect(id.startsWith('change_'), isTrue);
      // Deterministic for identical input.
      expect(changeReadStateId(change), equals(id));
    });

    test('re-changing the same slot with identical content at a later time becomes unread again', () {
      final firstCancel = SchoolChange(
        date: '2026-12-04',
        period: '1',
        subject: 'プログラミング',
        what: '休講',
        at: DateTime(2026, 12, 2, 10, 0),
      );
      final secondCancel = SchoolChange(
        date: '2026-12-04',
        period: '1',
        subject: 'プログラミング',
        what: '休講',
        at: DateTime(2026, 12, 3, 8, 30),
      );

      final firstId = changeReadStateId(firstCancel);
      final secondId = changeReadStateId(secondCancel);
      expect(secondId, isNot(equals(firstId)));

      final readStates = {
        firstId: ReadStateEntry(
          id: firstId,
          type: 'change',
          readAt: DateTime(2026, 12, 2, 11, 0),
        ),
      };
      expect(isChangeRead(firstCancel, readStates), isTrue);
      expect(isChangeRead(secondCancel, readStates), isFalse);

      // Different content on the same slot (even if `at` is missing) also produces distinct IDs.
      const roomChangeA = SchoolChange(
        date: '2026-12-04',
        period: '1',
        subject: 'プログラミング',
        what: '教室 101 → 202',
      );
      const roomChangeB = SchoolChange(
        date: '2026-12-04',
        period: '1',
        subject: 'プログラミング',
        what: '教室 101 → 303',
      );
      expect(changeReadStateId(roomChangeA), isNot(equals(changeReadStateId(roomChangeB))));
    });

    test('read items stay visible for 7 days and disappear after 7 days', () {
      final keptNotice = SchoolNotice(
        id: 'kept',
        grade: 1,
        course: 'IT',
        title: '7日前の既読',
        createdAt: DateTime(2026, 11, 25),
      );
      final droppedNotice = SchoolNotice(
        id: 'dropped',
        grade: 1,
        course: 'IT',
        title: '8日前の既読',
        createdAt: DateTime(2026, 11, 24),
      );
      final readStates = {
        noticeReadStateId('kept'): ReadStateEntry(
          id: noticeReadStateId('kept'),
          type: 'notice',
          readAt: DateTime(2026, 11, 26, 10), // 7 days ago
        ),
        noticeReadStateId('dropped'): ReadStateEntry(
          id: noticeReadStateId('dropped'),
          type: 'notice',
          readAt: DateTime(2026, 11, 25, 10), // 8 days ago
        ),
      };

      final items = buildNotificationItems(
        notices: [keptNotice, droppedNotice],
        changes: const [],
        assignments: const [],
        readStates: readStates,
        now: now,
      );

      expect(items.length, 1);
      expect(items.single.id, noticeReadStateId('kept'));
      expect(items.single.isRead, isTrue);
    });

    test('unread changes before today are excluded; today/future unread and recently read past changes stay', () {
      final pastUnread = SchoolChange(
        date: '2026-12-02', // yesterday
        period: '1',
        subject: '数学',
        what: '休講',
        at: DateTime(2026, 12, 1, 9),
      );
      final pastRead = SchoolChange(
        date: '2026-12-01', // 2 days ago, already read yesterday
        period: '2',
        subject: '英語',
        what: '教室変更',
        at: DateTime(2026, 12, 1, 8),
      );
      final todayUnread = SchoolChange(
        date: '2026-12-03', // today
        period: '3',
        subject: 'プログラミング',
        what: '休講',
        at: DateTime(2026, 12, 3, 7),
      );
      final futureUnread = SchoolChange(
        date: '2026-12-04', // tomorrow
        period: '4',
        subject: 'ネットワーク',
        what: '補講',
        at: DateTime(2026, 12, 3, 8),
      );

      final pastReadId = changeReadStateId(pastRead);
      final items = buildNotificationItems(
        notices: const [],
        changes: [pastUnread, pastRead, todayUnread, futureUnread],
        assignments: const [],
        readStates: {
          pastReadId: ReadStateEntry(
            id: pastReadId,
            type: 'change',
            readAt: DateTime(2026, 12, 2, 12), // within 7-day retention
          ),
        },
        now: now,
      );

      final unreadTitles = items.where((i) => !i.isRead).map((i) => i.title).toList();
      final readTitles = items.where((i) => i.isRead).map((i) => i.title).toList();
      expect(unreadTitles, containsAll(['プログラミング · 休講', 'ネットワーク · 補講']));
      expect(unreadTitles, isNot(contains('数学 · 休講')));
      expect(readTitles, equals(['英語 · 教室変更']));
    });

    test('unread notices older than 14 days are excluded unless edited within 14 days', () {
      final day14 = SchoolNotice(
        id: 'n_day14',
        grade: 1,
        course: 'IT',
        title: '14日前のお知らせ',
        createdAt: DateTime(2026, 11, 19, 9), // exactly 14 days before 12/3
      );
      final day15 = SchoolNotice(
        id: 'n_day15',
        grade: 1,
        course: 'IT',
        title: '15日前のお知らせ',
        createdAt: DateTime(2026, 11, 18, 23), // 15 days before 12/3
      );
      final oldButEdited = SchoolNotice(
        id: 'n_old_edited',
        grade: 1,
        course: 'IT',
        title: '古いけど訂正あり',
        createdAt: DateTime(2026, 11, 1, 9),
        editedAt: DateTime(2026, 12, 2, 10), // edited yesterday
      );
      final oldButReadRecently = SchoolNotice(
        id: 'n_old_read',
        grade: 1,
        course: 'IT',
        title: '古いが3日前に既読',
        createdAt: DateTime(2026, 11, 1, 9),
      );

      final oldReadId = noticeReadStateId('n_old_read');
      final items = buildNotificationItems(
        notices: [day14, day15, oldButEdited, oldButReadRecently],
        changes: const [],
        assignments: const [],
        readStates: {
          oldReadId: ReadStateEntry(
            id: oldReadId,
            type: 'notice',
            readAt: DateTime(2026, 11, 30, 12), // 3 days ago
          ),
        },
        now: now,
      );

      final unreadIds = items.where((i) => !i.isRead).map((i) => i.id).toList();
      final readIds = items.where((i) => i.isRead).map((i) => i.id).toList();
      expect(unreadIds, containsAll([noticeReadStateId('n_day14'), noticeReadStateId('n_old_edited')]));
      expect(unreadIds, isNot(contains(noticeReadStateId('n_day15'))));
      expect(readIds, equals([oldReadId]));
    });

    test('ReadStatesRepository.markAllRead saves readStates even when school_reads is rejected', () async {
      final savedReadStates = <String>[];
      var schoolReadsAttempts = 0;

      final repo = ReadStatesRepository(
        readStatesBatchWriter: (uid, chunk) async {
          savedReadStates.addAll(chunk.map((w) => '$uid:${w.itemId}'));
        },
        schoolReadsBatchWriter: (chunk) async {
          schoolReadsAttempts++;
          throw Exception('permission-denied on school_reads');
        },
      );

      // Must complete without throwing despite school_reads rejection.
      await repo.markAllRead(
        uid: 'stu1',
        writes: const [
          ReadStateWrite(
            itemId: 'notice_n1',
            type: 'notice',
            schoolDomain: 'school.test',
            schoolReadTarget: 'n_n1',
          ),
        ],
      );

      expect(savedReadStates, equals(['stu1:notice_n1']));
      expect(schoolReadsAttempts, 1);
    });

    test('ReadStatesRepository.markAllRead rethrows on readStates failure and skips school_reads', () async {
      var schoolReadsAttempts = 0;

      final repo = ReadStatesRepository(
        readStatesBatchWriter: (uid, chunk) async {
          throw Exception('readStates unavailable');
        },
        schoolReadsBatchWriter: (chunk) async {
          schoolReadsAttempts++;
        },
      );

      await expectLater(
        () => repo.markAllRead(
          uid: 'stu1',
          writes: const [
            ReadStateWrite(
              itemId: 'notice_n1',
              type: 'notice',
              schoolDomain: 'school.test',
              schoolReadTarget: 'n_n1',
            ),
          ],
        ),
        throwsA(isA<Exception>()),
      );
      expect(schoolReadsAttempts, 0);
    });

    test('chunkList splits >500 operations into chunks under WriteBatch limit', () {
      final ops = List.generate(1000, (i) => i);
      final chunks = chunkList(ops, maxPerChunk: ReadStatesRepository.maxBatchOps);
      expect(chunks.length, 3);
      for (final c in chunks) {
        expect(c.length, lessThanOrEqualTo(450));
      }
      expect(chunks.expand((c) => c).length, 1000);
    });
  });

  group('legacy readStates migration', () {
    test('migrates seen_notice_ids and school_changes_seen_at once and sets flag', () async {
      final seenAt = DateTime(2026, 12, 1, 12, 0);
      SharedPreferences.setMockInitialValues({
        kLegacySeenNoticeIdsKey: ['n1', 'n2'],
        kLegacyChangesSeenAtKey: seenAt.millisecondsSinceEpoch,
      });
      final prefs = await SharedPreferences.getInstance();
      final repo = _FakeReadStatesRepository();
      addTearDown(repo.dispose);

      final oldChange = SchoolChange(
        date: '2026-12-01',
        period: '1',
        subject: '数学',
        what: '休講',
        at: DateTime(2026, 12, 1, 10, 0),
      );
      final newChange = SchoolChange(
        date: '2026-12-02',
        period: '2',
        subject: '英語',
        what: '教室変更',
        at: DateTime(2026, 12, 2, 10, 0),
      );

      await migrateLegacyReadStates(
        uid: 'u1',
        repository: repo,
        existingReadStates: const {},
        changes: [oldChange, newChange],
        prefsOverride: prefs,
      );

      expect(prefs.getBool('${kReadStatesMigratedPrefix}u1'), isTrue);
      expect(repo.recordedCalls.length, 1);
      final writtenIds = repo.recordedCalls.single.map((w) => w.itemId).toSet();
      expect(writtenIds, {
        noticeReadStateId('n1'),
        noticeReadStateId('n2'),
        changeReadStateId(oldChange),
      });
      expect(writtenIds.contains(changeReadStateId(newChange)), isFalse);

      // Second call skips because flag is set.
      await migrateLegacyReadStates(
        uid: 'u1',
        repository: repo,
        existingReadStates: repo.store,
        changes: [oldChange, newChange],
        prefsOverride: prefs,
      );
      expect(repo.recordedCalls.length, 1);
    });

    test('does not set completion flag on write failure so next launch retries', () async {
      SharedPreferences.setMockInitialValues({
        kLegacySeenNoticeIdsKey: ['n1'],
      });
      final prefs = await SharedPreferences.getInstance();
      final repo = _FakeReadStatesRepository()..failNextWrite = true;
      addTearDown(repo.dispose);

      await migrateLegacyReadStates(
        uid: 'u2',
        repository: repo,
        existingReadStates: const {},
        changes: const [],
        prefsOverride: prefs,
      );

      expect(prefs.getBool('${kReadStatesMigratedPrefix}u2'), isNull);
    });
  });

  group('NotificationsScreen widget', () {
    final today = DateTime(2026, 12, 3);

    Widget buildScreen({
      required _FakeReadStatesRepository repo,
      List<SchoolNotice> notices = const [],
      List<SchoolChange> changes = const [],
      List<AssignmentModel> assignments = const [],
      bool isTeacher = false,
      String? domain = 'school.test',
    }) {
      return ToastificationWrapper(
        child: ProviderScope(
          overrides: [
            authStateProvider.overrideWith((_) => Stream.value(buildUser(uid: 'u1'))),
            readStatesRepositoryProvider.overrideWithValue(repo),
            readStatesMigrationProvider.overrideWithValue(null),
            schoolDomainProvider.overrideWithValue(domain),
            schoolRoleProvider.overrideWithValue((teacher: isTeacher, admin: false)),
            schoolClassProvider.overrideWithValue((grade: 1, course: 'IT')),
            schoolInfoProvider.overrideWith((_) => Stream.value(null)),
            schoolNoticesProvider.overrideWith((_) => Stream.value(notices)),
            schoolChangesProvider.overrideWith((_) => Stream.value(changes)),
            assignmentsStreamProvider.overrideWith((_) => Stream.value(assignments)),
            todayProvider.overrideWith((_) => Stream.value(today)),
          ],
          child: const MaterialApp(home: NotificationsScreen()),
        ),
      );
    }

    testWidgets('shows empty state when there are 0 notifications', (tester) async {
      final repo = _FakeReadStatesRepository();
      addTearDown(repo.dispose);

      await tester.pumpWidget(buildScreen(repo: repo));
      await tester.pumpAndSettle();

      expect(find.text(AppStrings.t('notif_center_empty_title')), findsOneWidget);
    });

    testWidgets('renders edited badge, due today, overdue, and read section + category filters',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final editedNotice = SchoolNotice(
        id: 'n_edited',
        grade: 1,
        course: 'IT',
        title: '教室が変更されました',
        createdAt: DateTime(2026, 12, 1, 9),
        editedAt: DateTime(2026, 12, 3, 9),
      );
      final readNotice = SchoolNotice(
        id: 'n_read',
        grade: 1,
        course: 'IT',
        title: '既読の案内',
        createdAt: DateTime(2026, 12, 1, 8),
      );
      final change = SchoolChange(
        date: '2026-12-04',
        period: '1',
        subject: 'プログラミング',
        what: '休講',
        at: DateTime(2026, 12, 3, 8),
      );
      final dueToday = buildAssignment(
        id: 'a_today',
        title: '今日のレポート',
        dueDate: DateTime(2026, 12, 3),
        createdAt: DateTime(2026, 12, 2, 10),
      );
      final overdue = buildAssignment(
        id: 'a_overdue',
        title: '期限切れ課題',
        dueDate: DateTime(2026, 12, 1),
        createdAt: DateTime(2026, 11, 30, 10),
      );

      final repo = _FakeReadStatesRepository(initial: {
        noticeReadStateId('n_edited'): ReadStateEntry(
          id: noticeReadStateId('n_edited'),
          type: 'notice',
          readAt: DateTime(2026, 12, 2, 10),
        ),
        noticeReadStateId('n_read'): ReadStateEntry(
          id: noticeReadStateId('n_read'),
          type: 'notice',
          readAt: DateTime(2026, 12, 2, 10),
        ),
      });
      addTearDown(repo.dispose);

      await tester.pumpWidget(buildScreen(
        repo: repo,
        notices: [editedNotice, readNotice],
        changes: [change],
        assignments: [dueToday, overdue],
      ));
      await tester.pumpAndSettle();

      expect(find.text('教室が変更されました'), findsOneWidget);
      expect(find.text(AppStrings.t('notif_center_edited_badge')), findsOneWidget);
      expect(find.text('プログラミング · 休講'), findsOneWidget);
      expect(find.text('今日のレポート'), findsOneWidget);
      expect(find.text(AppStrings.t('notif_center_due_today')), findsOneWidget);
      expect(find.text('期限切れ課題'), findsOneWidget);
      expect(find.text(AppStrings.t('due_overdue')), findsOneWidget);
      expect(find.text(AppStrings.t('notif_center_read_section')), findsOneWidget);
      expect(find.text('既読の案内'), findsOneWidget);

      // Filter to 変更 only
      await tester.tap(find.text('${AppStrings.t('notif_center_filter_change')} (1)'));
      await tester.pumpAndSettle();
      expect(find.text('プログラミング · 休講'), findsOneWidget);
      expect(find.text('今日のレポート'), findsNothing);
    });

    testWidgets('mark all read asks confirmation, skips deadlines, and skips school_reads for teachers',
        (tester) async {
      final notice = SchoolNotice(
        id: 'n1',
        grade: 1,
        course: 'IT',
        title: '重要連絡',
        createdAt: DateTime(2026, 12, 3, 9),
      );
      final deadline = buildAssignment(
        id: 'a1',
        title: '提出課題',
        dueDate: DateTime(2026, 12, 4),
      );

      final repo = _FakeReadStatesRepository();
      addTearDown(repo.dispose);

      await tester.pumpWidget(buildScreen(
        repo: repo,
        notices: [notice],
        assignments: [deadline],
        isTeacher: true,
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text(AppStrings.t('notif_center_mark_all_read')));
      await tester.pumpAndSettle();

      // Confirmation dialog is shown.
      expect(find.text(AppStrings.t('notif_center_mark_all_confirm_title')), findsOneWidget);

      await tester.tap(find.text(AppStrings.t('notif_center_mark_all_confirm_btn')));
      await tester.pumpAndSettle();

      expect(repo.recordedCalls.length, 1);
      final writes = repo.recordedCalls.single;
      expect(writes.length, 1);
      expect(writes.single.itemId, noticeReadStateId('n1'));
      // Teacher must never write to school_reads.
      expect(writes.single.schoolReadTarget, isNull);
      // Deadline still remains unread on screen.
      expect(find.text('提出課題'), findsOneWidget);
    });

    testWidgets('write failure leaves item unread and displays an error toast',
        (tester) async {
      final notice = SchoolNotice(
        id: 'n_fail',
        grade: 1,
        course: 'IT',
        title: '失敗テスト',
        createdAt: DateTime(2026, 12, 3, 9),
      );
      final repo = _FakeReadStatesRepository()..failNextWrite = true;
      addTearDown(repo.dispose);

      await tester.pumpWidget(buildScreen(repo: repo, notices: [notice]));
      await tester.pumpAndSettle();

      await tester.tap(find.text(AppStrings.t('notif_center_mark_all_read')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(AppStrings.t('notif_center_mark_all_confirm_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));

      expect(repo.store.containsKey(noticeReadStateId('n_fail')), isFalse);
      expect(find.text(AppStrings.t('notif_center_mark_read_error')), findsOneWidget);
      // Flush toast timer so widget test finishes cleanly.
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    });
  });
}
