import 'package:edu_planner_ai/core/providers/clock_provider.dart';
import 'package:edu_planner_ai/core/theme/app_colors.dart';
import 'package:edu_planner_ai/features/notifications/models/notification_item.dart';
import 'package:edu_planner_ai/features/notifications/providers/notifications_provider.dart';
import 'package:edu_planner_ai/features/school/models/school.dart';
import 'package:edu_planner_ai/features/school/models/school_notice.dart';
import 'package:edu_planner_ai/features/school/school_providers.dart';
import 'package:edu_planner_ai/features/school/screens/board_screen.dart';
import 'package:edu_planner_ai/features/school/widgets/day_group_card.dart';
import 'package:edu_planner_ai/features/school/widgets/school_notices_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

SchoolNotice _n(String id,
        {bool urgent = false,
        int day = 1,
        int hour = 10,
        String subject = '',
        NoticeCategory c = NoticeCategory.contact}) =>
    SchoolNotice(
        id: id,
        grade: 1,
        course: '農業',
        title: id,
        urgent: urgent,
        subject: subject,
        category: c,
        createdAt: DateTime(2026, 11, day, hour));

Widget _app(
  List<SchoolNotice> notices, {
  String? subject,
  List<SchoolChange> changes = const [],
  DateTime? today,
}) =>
    ProviderScope(
      overrides: [
        myNoticesProvider.overrideWithValue(notices),
        readStatesProvider.overrideWith((_) => Stream.value(const <String, ReadStateEntry>{})),
        schoolChangesProvider.overrideWith((ref) => Stream.value(changes)),
        schoolInfoProvider.overrideWith((ref) => Stream.value(null)),
        if (today != null) todayProvider.overrideWith((ref) => Stream.value(today)),
      ],
      child: MaterialApp(home: BoardScreen(subject: subject)),
    );

void main() {
  setUpAll(() => initializeDateFormatting('ja'));
  setUp(() => AppColors.applyBrightness(Brightness.dark));

  test('sortBoard pins urgent notices, then newest first', () {
    final sorted = sortBoard([_n('old', day: 1), _n('urgent', urgent: true, day: 2), _n('new', day: 5)]);
    expect(sorted.map((n) => n.id), ['urgent', 'new', 'old']);
  });

  test('groupNoticesByDay groups notices by calendar day, newest day first', () {
    final groups = groupNoticesByDay([
      _n('d1-am', day: 1, hour: 9),
      _n('d5-am', day: 5, hour: 8),
      _n('d1-pm', day: 1, hour: 15),
      _n('d5-pm', day: 5, hour: 18),
    ]);
    expect(groups.length, 2);
    expect(groups[0].day, DateTime(2026, 11, 5));
    expect(groups[0].items.map((n) => n.id), ['d5-pm', 'd5-am']);
    expect(groups[1].day, DateTime(2026, 11, 1));
    expect(groups[1].items.map((n) => n.id), ['d1-pm', 'd1-am']);
  });

  test('notice parsing: category default, subject match, https-only link', () {
    final old = SchoolNotice.fromMap('a', {'grade': 1, 'title': 't'});
    expect(old.category, NoticeCategory.contact);
    expect(old.safeLink, isNull);
    final n = SchoolNotice.fromMap('b', {'grade': 1, 'title': 't', 'category': 'change', 'subject': ' 数学 ', 'link': 'https://drive.google.com/x'});
    expect(n.category, NoticeCategory.change);
    expect(n.hasSubject('数学'), isTrue);
    expect(n.hasSubject('英語'), isFalse);
    expect(n.safeLink?.host, 'drive.google.com');
    for (final bad in ['http://a.jp', 'javascript:alert(1)', 'https://']) {
      expect(SchoolNotice.fromMap('c', {'grade': 1, 'title': 't', 'link': bad}).safeLink, isNull, reason: bad);
    }
  });

  testWidgets('filters by the subject it was opened with, and by category', (tester) async {
    await tester.pumpWidget(_app([
      _n('math-change', subject: '数学', c: NoticeCategory.change),
      _n('math-contact', subject: '数学'),
      _n('english', subject: '英語'),
    ], subject: '数学'));
    await tester.pumpAndSettle();
    expect(find.byType(NoticeRow), findsNWidgets(2));
    expect(find.text('english'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, NoticeCategory.change.label));
    await tester.pumpAndSettle();
    expect(find.byType(NoticeRow), findsOneWidget);
    expect(find.text('math-change'), findsOneWidget);

    // Clearing the subject chip shows the whole class board for that category.
    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    expect(find.byType(NoticeRow), findsOneWidget);
  });

  testWidgets('separates notices and changes into distinct DayGroupCards per day', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(
      [
        _n('urgent-old', urgent: true, day: 1),
        _n('today-1', day: 5, hour: 12),
        _n('today-2', day: 5, hour: 9, c: NoticeCategory.assignment),
        _n('older', day: 2),
      ],
      changes: [
        SchoolChange(date: '2026-11-06', period: '1', subject: '数学', what: '休講', at: DateTime(2026, 11, 5, 11)),
        SchoolChange(date: '2026-11-05', period: '3', subject: '英語', what: 'A101→B202', at: DateTime(2026, 11, 5, 10)),
      ],
      today: DateTime(2026, 11, 5),
    ));
    await tester.pumpAndSettle();

    // 2 change day cards + 1 pinned urgent card + 2 notice day cards = 5 cards.
    expect(find.byType(DayGroupCard), findsNWidgets(5));
    expect(find.text('11月6日（金）'), findsOneWidget);
    expect(find.text('11月5日（木）'), findsNWidgets(2));
    expect(find.text('11月2日（月）'), findsOneWidget);
    expect(find.text('今日'), findsNWidgets(2));
  });

  testWidgets('shows an empty state when nothing matches', (tester) async {
    await tester.pumpWidget(_app(const []));
    await tester.pumpAndSettle();
    expect(find.byType(NoticeRow), findsNothing);
    expect(find.byType(ChoiceChip), findsNWidgets(4));
  });
}
