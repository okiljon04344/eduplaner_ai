import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toastification/toastification.dart';
import 'package:edu_planner_ai/core/l10n/app_strings.dart';
import 'package:edu_planner_ai/features/auth/providers/auth_provider.dart';
import 'package:edu_planner_ai/features/school/models/school.dart';
import 'package:edu_planner_ai/features/school/school_providers.dart';
import 'package:edu_planner_ai/features/school/widgets/owner_school_picker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const schoolA = SchoolInfo(
    domain: 'school-a.ed.jp',
    name: 'School A',
    periods: [],
    grades: [1, 2],
    courses: ['IT'],
  );
  const schoolB = SchoolInfo(
    domain: 'school-b.ed.jp',
    name: 'School B',
    periods: [],
    grades: [1],
    courses: ['AI'],
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppStrings.load('ja');
  });

  group('isOwnerFromToken', () {
    test('returns true only when owner==true, emailVerified, and google.com', () {
      expect(
        isOwnerFromToken(
          claims: {'owner': true},
          emailVerified: true,
          signInProvider: 'google.com',
        ),
        isTrue,
      );
    });

    test('rejects spoofed string claim, unverified email, or non-Google provider', () {
      expect(
        isOwnerFromToken(
          claims: {'owner': 'true'},
          emailVerified: true,
          signInProvider: 'google.com',
        ),
        isFalse,
      );
      expect(
        isOwnerFromToken(
          claims: {'owner': true},
          emailVerified: false,
          signInProvider: 'google.com',
        ),
        isFalse,
      );
      expect(
        isOwnerFromToken(
          claims: {'owner': true},
          emailVerified: true,
          signInProvider: 'password',
        ),
        isFalse,
      );
      expect(
        isOwnerFromToken(
          claims: null,
          emailVerified: true,
          signInProvider: 'google.com',
        ),
        isFalse,
      );
    });
  });

  group('SchoolInfo.canEdit with isOwner', () {
    test('allows owner on any slot even when not in admins or teachers', () {
      const slot = SchoolSlot(
        period: '1',
        subject: 'Math',
        teacher: 'Tanaka',
        room: '101',
        note: '',
        status: SchoolSlotStatus.normal,
      );

      expect(
        schoolA.canEdit(
          uid: 'owner_uid',
          email: 'owner@gmail.com',
          grade: 1,
          course: 'IT',
          slot: slot,
          isOwner: false,
        ),
        isFalse,
      );
      expect(
        schoolA.canEdit(
          uid: 'owner_uid',
          email: 'owner@gmail.com',
          grade: 1,
          course: 'IT',
          slot: slot,
          isOwner: true,
        ),
        isTrue,
      );
    });
  });

  group('owner providers', () {
    test('schoolRoleProvider grants teacher & admin when owner even if schoolInfo is null', () {
      final container = ProviderContainer(
        overrides: [
          authStateProvider.overrideWith((ref) => Stream.value(null)),
          isOwnerDevProvider.overrideWith((ref) async => true),
          schoolInfoProvider.overrideWith((ref) => Stream.value(null)),
        ],
      );
      addTearDown(container.dispose);

      // Pump future provider resolution.
      return container.read(isOwnerDevProvider.future).then((_) {
        final role = container.read(schoolRoleProvider);
        expect(role.teacher, isTrue);
        expect(role.admin, isTrue);
      });
    });

    test('ownerSelectedDomainProvider persists selection and drives schoolDomainProvider', () async {
      final container = ProviderContainer(
        overrides: [
          authStateProvider.overrideWith((ref) => Stream.value(null)),
          isOwnerDevProvider.overrideWith((ref) async => true),
          allSchoolsProvider.overrideWith((ref) => Stream.value([schoolA, schoolB])),
        ],
      );
      addTearDown(container.dispose);

      await container.read(isOwnerDevProvider.future);
      await container.read(allSchoolsProvider.future);

      // Defaults to first school when no selection was persisted.
      expect(container.read(schoolDomainProvider), 'school-a.ed.jp');

      // Selecting school B updates provider and persists to SharedPreferences.
      await container.read(ownerSelectedDomainProvider.notifier).select('school-b.ed.jp');
      expect(container.read(schoolDomainProvider), 'school-b.ed.jp');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(kOwnerSelectedDomainPrefKey), 'school-b.ed.jp');
    });
  });

  group('isReauthRequiredError & dialog', () {
    test('matches only failed-precondition REAUTH_REQUIRED', () {
      expect(
        isReauthRequiredError(
          FirebaseFunctionsException(
            code: 'failed-precondition',
            message: kReauthRequiredErrorMessage,
          ),
        ),
        isTrue,
      );
      expect(
        isReauthRequiredError(
          FirebaseFunctionsException(
            code: 'failed-precondition',
            message: 'Other error',
          ),
        ),
        isFalse,
      );
      expect(
        isReauthRequiredError(
          FirebaseFunctionsException(
            code: 'permission-denied',
            message: kReauthRequiredErrorMessage,
          ),
        ),
        isFalse,
      );
      expect(isReauthRequiredError(Exception('REAUTH_REQUIRED')), isFalse);
    });

    testWidgets('handleOwnerReauthError displays localized re-login dialog', (tester) async {
      bool? handled;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authStateProvider.overrideWith((ref) => Stream.value(null)),
          ],
          child: ToastificationWrapper(
            child: MaterialApp(
              home: Consumer(
                builder: (context, ref, _) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () async {
                      handled = await handleOwnerReauthError(
                        context,
                        ref,
                        FirebaseFunctionsException(
                          code: 'failed-precondition',
                          message: kReauthRequiredErrorMessage,
                        ),
                      );
                    },
                    child: const Text('Trigger'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Trigger'));
      await tester.pumpAndSettle();

      expect(find.text(AppStrings.t('owner_reauth_title')), findsOneWidget);
      expect(find.text(AppStrings.t('owner_reauth_body')), findsOneWidget);
      expect(find.text(AppStrings.t('owner_reauth_action')), findsOneWidget);

      await tester.tap(find.text(AppStrings.t('btn_cancel')));
      await tester.pumpAndSettle();
      expect(handled, isTrue);
    });

    testWidgets('OwnerSettingsControls is hidden for non-owners and visible for owners', (tester) async {
      // Non-owner -> hidden
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('non-owner-scope'),
          overrides: [
            authStateProvider.overrideWith((ref) => Stream.value(null)),
            isOwnerDevProvider.overrideWith((ref) async => false),
          ],
          child: const MaterialApp(
            home: Scaffold(body: OwnerSettingsControls()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(AppStrings.t('owner_school_picker_title')), findsNothing);

      // Owner -> visible with target school name and refresh action
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('owner-scope'),
          overrides: [
            authStateProvider.overrideWith((ref) => Stream.value(null)),
            isOwnerDevProvider.overrideWith((ref) async => true),
            allSchoolsProvider.overrideWith((ref) => Stream.value([schoolA, schoolB])),
            schoolInfoProvider.overrideWith((ref) => Stream.value(schoolA)),
          ],
          child: const ToastificationWrapper(
            child: MaterialApp(
              home: Scaffold(body: OwnerSettingsControls()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(AppStrings.t('owner_school_picker_title')), findsOneWidget);
      expect(find.text(AppStrings.t('owner_refresh_role')), findsOneWidget);
      expect(find.text('School A (school-a.ed.jp)'), findsOneWidget);
    });
  });
}
