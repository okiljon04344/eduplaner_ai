import 'package:edu_planner_ai/core/l10n/app_strings.dart';
import 'package:edu_planner_ai/core/providers/clock_provider.dart';
import 'package:edu_planner_ai/core/theme/app_colors.dart';
import 'package:edu_planner_ai/features/assignments/models/assignment_model.dart';
import 'package:edu_planner_ai/features/assignments/providers/assignments_provider.dart';
import 'package:edu_planner_ai/features/auth/models/user_model.dart';
import 'package:edu_planner_ai/features/auth/providers/auth_provider.dart';
import 'package:edu_planner_ai/features/home/widgets/greeting_header.dart';
import 'package:edu_planner_ai/features/notifications/models/notification_item.dart';
import 'package:edu_planner_ai/features/notifications/providers/notifications_provider.dart';
import 'package:edu_planner_ai/features/school/models/school.dart';
import 'package:edu_planner_ai/features/school/models/school_notice.dart';
import 'package:edu_planner_ai/features/school/school_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../../support/fakes.dart';

final _now = DateTime(2026, 10, 29, 9);

String _greeting(String name) =>
    AppStrings.t('home_greet_morning', {'name': name});

Widget _harness({
  required UserModel? user,
  required List<AssignmentModel> assignments,
  List<SchoolNotice> notices = const [],
  List<SchoolChange> changes = const [],
  Map<String, ReadStateEntry> readStates = const {},
}) {
  return ProviderScope(
    overrides: [
      authStateProvider.overrideWith((_) => Stream<UserModel?>.value(user)),
      assignmentsStreamProvider.overrideWith((_) => Stream.value(assignments)),
      readStatesProvider.overrideWith((_) => Stream.value(readStates)),
      readStatesMigrationProvider.overrideWithValue(null),
      schoolClassProvider.overrideWithValue((grade: 1, course: 'IT')),
      schoolInfoProvider.overrideWith((_) => Stream.value(null)),
      schoolNoticesProvider.overrideWith((_) => Stream.value(notices)),
      schoolChangesProvider.overrideWith((_) => Stream.value(changes)),
      minuteTickProvider.overrideWith((_) => Stream.value(_now)),
      todayProvider.overrideWith((_) => Stream.value(DateTime(2026, 10, 29))),
    ],
    child: const MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: EdgeInsets.all(16),
          child: SizedBox(width: 400, child: GreetingHeader()),
        ),
      ),
    ),
  );
}

void main() {
  setUpAll(() => initializeDateFormatting());
  setUp(() => AppColors.applyBrightness(Brightness.dark));
  tearDown(() => AppColors.applyBrightness(Brightness.dark));

  test('greetingKey follows the time of day', () {
    expect(GreetingHeader.greetingKey(DateTime(2026, 1, 1, 9)), 'home_greet_morning');
    expect(GreetingHeader.greetingKey(DateTime(2026, 1, 1, 13)), 'home_greet_day');
    expect(GreetingHeader.greetingKey(DateTime(2026, 1, 1, 19)), 'home_greet_evening');
  });

  testWidgets('greets the current user by name', (tester) async {
    await tester.pumpWidget(_harness(user: buildUser(name: '田中太郎'), assignments: const []));
    await tester.pumpAndSettle();

    expect(find.text(_greeting('田中太郎')), findsOneWidget);
  });

  testWidgets('falls back to the guest name when no user is signed in', (tester) async {
    await tester.pumpWidget(_harness(user: null, assignments: const []));
    await tester.pumpAndSettle();

    expect(find.text(_greeting(AppStrings.t('home_guest'))), findsOneWidget);
  });

  testWidgets('bell has no badge when unread count is 0', (tester) async {
    await tester.pumpWidget(_harness(
      user: buildUser(),
      assignments: [
        buildAssignment(dueDate: DateTime(2026, 11, 29)),
      ],
    ));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.notifications_none_rounded), findsOneWidget);
    expect(find.byKey(const ValueKey('unread-badge')), findsNothing);
  });

  testWidgets('bell shows exact unread count across notices, changes, and deadlines',
      (tester) async {
    await tester.pumpWidget(_harness(
      user: buildUser(),
      assignments: [
        buildAssignment(id: 'a1', dueDate: DateTime(2026, 10, 30)),
        buildAssignment(id: 'a2', dueDate: DateTime(2026, 10, 27)), // -2d overdue
      ],
      notices: [
        SchoolNotice(
          id: 'n1',
          grade: 1,
          course: 'IT',
          title: '未読連絡',
          createdAt: DateTime(2026, 10, 29, 8),
        ),
      ],
      changes: [
        SchoolChange(
          date: '2026-10-30',
          period: '1',
          subject: '数学',
          what: '休講',
          at: DateTime(2026, 10, 29, 7),
        ),
      ],
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('unread-badge')), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
  });

  testWidgets('bell badge caps display at 99+ when unread count exceeds 99',
      (tester) async {
    final manyNotices = [
      for (var i = 0; i < 105; i++)
        SchoolNotice(
          id: 'n_$i',
          grade: 1,
          course: 'IT',
          title: '連絡$i',
          createdAt: DateTime(2026, 10, 29, 8),
        ),
    ];
    await tester.pumpWidget(_harness(
      user: buildUser(),
      assignments: const [],
      notices: manyNotices,
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('unread-badge')), findsOneWidget);
    expect(find.text('99+'), findsOneWidget);
  });

  testWidgets('renders cleanly in both dark and light themes', (tester) async {
    for (final brightness in [Brightness.dark, Brightness.light]) {
      AppColors.applyBrightness(brightness);
      await tester.pumpWidget(_harness(user: buildUser(name: 'テスト'), assignments: const []));
      await tester.pumpAndSettle();

      expect(find.text(_greeting('テスト')), findsOneWidget, reason: 'theme=$brightness');
      expect(tester.takeException(), isNull);
    }
  });
}
