import 'package:edu_planner_ai/core/theme/app_colors.dart';
import 'package:edu_planner_ai/features/notifications/models/notification_item.dart';
import 'package:edu_planner_ai/features/notifications/providers/notifications_provider.dart';
import 'package:edu_planner_ai/features/school/models/school_notice.dart';
import 'package:edu_planner_ai/features/school/school_providers.dart';
import 'package:edu_planner_ai/features/school/widgets/school_notices_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

Widget _buildCardApp({
  required List<SchoolNotice> notices,
  Map<String, ReadStateEntry> readStates = const {},
}) =>
    ProviderScope(
      overrides: [
        myNoticesProvider.overrideWithValue(notices),
        readStatesProvider.overrideWith((_) => Stream.value(readStates)),
      ],
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: SchoolNoticesCard()),
        ),
      ),
    );

void main() {
  setUpAll(() async {
    await initializeDateFormatting('ja');
  });

  setUp(() {
    AppColors.applyBrightness(Brightness.dark);
  });

  testWidgets('SchoolNoticesCard renders nothing for an empty list', (tester) async {
    await tester.pumpWidget(_buildCardApp(notices: const []));
    await tester.pumpAndSettle();

    expect(find.byType(SchoolNoticesCard), findsOneWidget);
    expect(find.text('お知らせ'), findsNothing);
    expect(find.text('すべて見る'), findsNothing);
    expect(find.byType(UrgentBadge), findsNothing);
    expect(find.byType(NoticeRow), findsNothing);
    expect(find.byIcon(Icons.campaign_outlined), findsNothing);
  });

  testWidgets('shows title + 緊急 badge for urgent notices and no badge for normal notices', (tester) async {
    final notices = [
      SchoolNotice(
        id: 'n_urgent',
        grade: 1,
        course: '農業',
        title: '明日は台風のため自宅待機',
        body: '外出を控えてください。',
        urgent: true,
        authorName: '佐藤教頭',
        createdAt: DateTime(2026, 11, 10, 8, 30),
      ),
      SchoolNotice(
        id: 'n_normal',
        grade: 1,
        course: '農業',
        title: '持ち物連絡',
        body: '作業服を持参のこと。',
        urgent: false,
        authorName: '田中先生',
        createdAt: DateTime(2026, 11, 10, 9, 0),
      ),
    ];

    await tester.pumpWidget(_buildCardApp(notices: notices));
    await tester.pumpAndSettle();

    expect(find.text('お知らせ'), findsOneWidget);
    expect(find.byIcon(Icons.campaign_outlined), findsOneWidget);
    expect(find.text('明日は台風のため自宅待機'), findsOneWidget);
    expect(find.text('持ち物連絡'), findsOneWidget);
    expect(find.byType(UrgentBadge), findsOneWidget);
    expect(find.text('緊急'), findsOneWidget);
    expect(find.byType(NoticeRow), findsNWidgets(2));
    expect(find.text('すべて見る'), findsOneWidget);
  });

  testWidgets('shows only the newest 3 on Home; the rest live on the 掲示板', (tester) async {
    final notices = [
      for (var i = 1; i <= 4; i++) SchoolNotice(id: 'n$i', grade: 2, title: 'お知らせ$i'),
    ];
    await tester.pumpWidget(_buildCardApp(notices: notices));
    await tester.pumpAndSettle();

    expect(find.byType(NoticeRow), findsNWidgets(3));
    expect(find.text('お知らせ3'), findsOneWidget);
    expect(find.text('お知らせ4'), findsNothing);
    expect(find.text('すべて見る'), findsOneWidget);
  });

  testWidgets('marks unread notices based on readStatesProvider including editedAt > readAt',
      (tester) async {
    final notices = [
      SchoolNotice(
        id: 'seen_1',
        grade: 1,
        title: '既読のお知らせ',
        createdAt: DateTime(2026, 11, 10, 8, 0),
      ),
      SchoolNotice(
        id: 'edited_1',
        grade: 1,
        title: '訂正されたお知らせ',
        createdAt: DateTime(2026, 11, 10, 8, 0),
        editedAt: DateTime(2026, 11, 10, 12, 0),
      ),
      SchoolNotice(
        id: 'unseen_1',
        grade: 1,
        title: '未読のお知らせ',
        createdAt: DateTime(2026, 11, 10, 8, 0),
      ),
    ];

    await tester.pumpWidget(_buildCardApp(
      notices: notices,
      readStates: {
        noticeReadStateId('seen_1'): ReadStateEntry(
          id: noticeReadStateId('seen_1'),
          type: 'notice',
          readAt: DateTime(2026, 11, 10, 9, 0),
        ),
        noticeReadStateId('edited_1'): ReadStateEntry(
          id: noticeReadStateId('edited_1'),
          type: 'notice',
          readAt: DateTime(2026, 11, 10, 9, 0),
        ),
      },
    ));
    await tester.pumpAndSettle();

    final seenRow = tester.widget<NoticeRow>(
      find.byWidgetPredicate((w) => w is NoticeRow && w.notice.id == 'seen_1'),
    );
    final editedRow = tester.widget<NoticeRow>(
      find.byWidgetPredicate((w) => w is NoticeRow && w.notice.id == 'edited_1'),
    );
    final unseenRow = tester.widget<NoticeRow>(
      find.byWidgetPredicate((w) => w is NoticeRow && w.notice.id == 'unseen_1'),
    );

    expect(seenRow.unread, isFalse);
    expect(editedRow.unread, isTrue);
    expect(unseenRow.unread, isTrue);
  });
}
