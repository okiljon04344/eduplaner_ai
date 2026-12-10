import 'package:edu_planner_ai/core/l10n/app_strings.dart';
import 'package:edu_planner_ai/features/app_update/app_update_checker.dart';
import 'package:edu_planner_ai/features/app_update/app_update_platform_stub.dart'
    as platform_stub;
import 'package:edu_planner_ai/features/app_update/providers/app_update_provider.dart';
import 'package:edu_planner_ai/features/app_update/widgets/app_update_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() async {
    await AppStrings.load('ja');
  });

  group('AppUpdateConfig.tryParse & URL allowlist', () {
    test('accepts valid Android config with official App Distribution hosts', () {
      for (final url in [
        'https://appdistribution.firebase.dev/i/abc123',
        'https://appdistribution.firebase.google.com/testerapps/1:1:android:a/releases/r1',
      ]) {
        final cfg = AppUpdateConfig.tryParse(
          {
            'latestBuild': 5,
            'minBuild': 2,
            'downloadUrl': url,
            'notes': '  不具合修正  ',
          },
          isWeb: false,
        );
        expect(cfg, isNotNull);
        expect(cfg?.latestBuild, 5);
        expect(cfg?.minBuild, 2);
        expect(cfg?.downloadUrl, url);
        expect(cfg?.notes, '不具合修正');
      }
    });

    test('truncates notes to 200 characters as plain text', () {
      final longNotes = 'あ' * 250;
      final cfg = AppUpdateConfig.tryParse(
        {
          'latestBuild': 2,
          'minBuild': 1,
          'downloadUrl': '',
          'notes': longNotes,
        },
        isWeb: true,
      );
      expect(cfg, isNotNull);
      expect(cfg?.notes.characters.length, kMaxUpdateNotesLength);
    });

    test('rejects invalid types, negative builds, and minBuild > latestBuild', () {
      final malformed = <Map<String, dynamic>>[
        {'latestBuild': '2', 'minBuild': 1, 'downloadUrl': '', 'notes': ''},
        {'latestBuild': 2, 'minBuild': '1', 'downloadUrl': '', 'notes': ''},
        {'latestBuild': 2.5, 'minBuild': 1, 'downloadUrl': '', 'notes': ''},
        {'latestBuild': -1, 'minBuild': 0, 'downloadUrl': '', 'notes': ''},
        {'latestBuild': 2, 'minBuild': -1, 'downloadUrl': '', 'notes': ''},
        {'latestBuild': 2, 'minBuild': 3, 'downloadUrl': '', 'notes': ''},
        {'latestBuild': 2, 'minBuild': 1, 'downloadUrl': 123, 'notes': ''},
        {'latestBuild': 2, 'minBuild': 1, 'downloadUrl': '', 'notes': 123},
      ];
      for (final raw in malformed) {
        expect(
          AppUpdateConfig.tryParse(raw, isWeb: false),
          isNull,
          reason: 'Should reject $raw',
        );
      }
    });

    test('rejects disallowed downloadUrl on Android and never launches it', () async {
      final disallowedUrls = [
        'http://appdistribution.firebase.dev/i/abc',
        'https://evil.example.com/app.apk',
        'https://evil.appdistribution.firebase.dev/i/abc',
        'https://appdistribution.firebase.dev@evil.com/i/abc',
        'javascript:alert(1)',
        '',
      ];

      for (final url in disallowedUrls) {
        expect(isAllowedDownloadUrl(url), isFalse, reason: 'URL=$url');

        var called = false;
        final ok = await platform_stub.performPlatformUpdate(
          downloadUrl: url,
          launcher: (_) async {
            called = true;
            return true;
          },
        );
        expect(ok, isFalse);
        expect(called, isFalse, reason: 'Must never launch disallowed URL: $url');

        final parsed = AppUpdateConfig.tryParse(
          {
            'latestBuild': 5,
            'minBuild': 5,
            'downloadUrl': url,
            'notes': '',
          },
          isWeb: false,
        );
        expect(parsed, isNull, reason: 'Config with empty/disallowed URL must be ignored: $url');
      }

      // Null downloadUrl on Android is also rejected (both optional and forced).
      expect(
        AppUpdateConfig.tryParse(
          {
            'latestBuild': 5,
            'minBuild': 5,
            'downloadUrl': null,
            'notes': '',
          },
          isWeb: false,
        ),
        isNull,
      );

      // Direct evaluateAppUpdate also suppresses Android prompt when downloadUrl is empty,
      // even for a forced update (currentBuild < minBuild).
      expect(
        evaluateAppUpdate(
          currentBuild: 1,
          config: const AppUpdateConfig(
            latestBuild: 5,
            minBuild: 5,
            downloadUrl: '',
            notes: '',
          ),
          isWeb: false,
        ),
        isNull,
      );

      Uri? launched;
      final ok = await platform_stub.performPlatformUpdate(
        downloadUrl: 'https://appdistribution.firebase.dev/i/valid123',
        launcher: (uri) async {
          launched = uri;
          return true;
        },
      );
      expect(ok, isTrue);
      expect(launched.toString(), 'https://appdistribution.firebase.dev/i/valid123');
    });
  });

  group('evaluateAppUpdate', () {
    const config = AppUpdateConfig(
      latestBuild: 5,
      minBuild: 3,
      downloadUrl: 'https://appdistribution.firebase.dev/i/ok',
      notes: '改善しました',
    );

    test('returns null when APP_BUILD is 0 (development build)', () {
      final result = evaluateAppUpdate(
        currentBuild: 0,
        config: config,
        isWeb: false,
      );
      expect(result, isNull);
    });

    test('returns optional prompt when minBuild <= current < latestBuild', () {
      final result = evaluateAppUpdate(
        currentBuild: 4,
        config: config,
        isWeb: false,
      );
      expect(result, isNotNull);
      expect(result?.isForced, isFalse);
    });

    test('returns forced prompt when current < minBuild even if dismissed', () {
      final result = evaluateAppUpdate(
        currentBuild: 2,
        config: config,
        isWeb: false,
        dismissedBuild: 5,
      );
      expect(result, isNotNull);
      expect(result?.isForced, isTrue);
    });

    test('returns null when up to date or dismissed in current session', () {
      expect(
        evaluateAppUpdate(currentBuild: 5, config: config, isWeb: false),
        isNull,
      );
      expect(
        evaluateAppUpdate(currentBuild: 6, config: config, isWeb: false),
        isNull,
      );
      expect(
        evaluateAppUpdate(
          currentBuild: 4,
          config: config,
          isWeb: false,
          dismissedBuild: 5,
        ),
        isNull,
      );
    });

    test('suppresses Web prompt when version.json is stale or unreadable', () {
      expect(
        evaluateAppUpdate(
          currentBuild: 2,
          config: config,
          isWeb: true,
          liveWebBuild: 4,
        ),
        isNull,
      );
      expect(
        evaluateAppUpdate(
          currentBuild: 2,
          config: config,
          isWeb: true,
          liveWebBuild: null,
        ),
        isNull,
      );
      final ready = evaluateAppUpdate(
        currentBuild: 4,
        config: config,
        isWeb: true,
        liveWebBuild: 5,
      );
      expect(ready, isNotNull);
      expect(ready?.isForced, isFalse);
    });

    test('parseVersionJsonBuild handles string and int build_number safely', () {
      expect(parseVersionJsonBuild('{"build_number":"7"}'), 7);
      expect(parseVersionJsonBuild('{"build_number":7}'), 7);
      expect(parseVersionJsonBuild('{"build_number":"-1"}'), isNull);
      expect(parseVersionJsonBuild('not json'), isNull);
    });
  });

  group('AppUpdateService & AppUpdateNotifier', () {
    test('does not fetch Firestore when APP_BUILD == 0', () async {
      var fetched = false;
      final service = AppUpdateService(
        currentBuildGetter: () => 0,
        platformGetter: () => 'android',
        configFetcher: (_) async {
          fetched = true;
          return {'latestBuild': 99, 'minBuild': 99, 'downloadUrl': '', 'notes': ''};
        },
      );
      expect(await service.check(), isNull);
      expect(fetched, isFalse);
    });

    test('returns null cleanly when Firestore fetch throws', () async {
      final service = AppUpdateService(
        currentBuildGetter: () => 1,
        platformGetter: () => 'android',
        configFetcher: (_) async => throw Exception('offline'),
      );
      expect(await service.check(), isNull);
    });

    test('ignores malformed Firestore config without prompting', () async {
      final service = AppUpdateService(
        currentBuildGetter: () => 1,
        platformGetter: () => 'android',
        configFetcher: (_) async => {
          'latestBuild': 5,
          'minBuild': 10,
          'downloadUrl': 'https://appdistribution.firebase.dev/i/test',
          'notes': '',
        },
      );
      expect(await service.check(), isNull);
    });

    test('Android suppresses both optional and forced prompts when downloadUrl is empty', () async {
      for (final minBuild in [1, 5]) {
        final service = AppUpdateService(
          currentBuildGetter: () => 1,
          platformGetter: () => 'android',
          configFetcher: (_) async => {
            'latestBuild': 5,
            'minBuild': minBuild,
            'downloadUrl': '',
            'notes': '更新',
          },
        );
        expect(await service.check(), isNull, reason: 'minBuild=$minBuild');
      }
    });

    test('Web suppresses dialog when live version.json is older than Firestore', () async {
      final service = AppUpdateService(
        currentBuildGetter: () => 1,
        platformGetter: () => 'web',
        configFetcher: (_) async => {
          'latestBuild': 3,
          'minBuild': 1,
          'downloadUrl': '',
          'notes': '更新',
        },
        webBuildFetcher: () async => 2,
      );
      expect(await service.check(), isNull);
    });

    test('dismissLater hides optional prompt for same build in session, not forced', () async {
      final container = ProviderContainer(
        overrides: [
          appUpdateServiceProvider.overrideWithValue(
            AppUpdateService(
              currentBuildGetter: () => 2,
              platformGetter: () => 'web',
              configFetcher: (_) async => {
                'latestBuild': 3,
                'minBuild': 1,
                'downloadUrl': '',
                'notes': '改善',
              },
              webBuildFetcher: () async => 3,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(appUpdateProvider.notifier).checkForUpdate();
      expect(container.read(appUpdateProvider).prompt?.isForced, isFalse);

      container.read(appUpdateProvider.notifier).dismissLater();
      expect(container.read(appUpdateProvider).prompt, isNull);
      expect(container.read(appUpdateProvider).dismissedBuild, 3);

      // Re-checking same build stays dismissed for the session.
      await container.read(appUpdateProvider.notifier).checkForUpdate();
      expect(container.read(appUpdateProvider).prompt, isNull);
    });
  });

  group('AppUpdateDialog widget', () {
    testWidgets('shows Update, Later, and plain-text notes for optional update',
        (tester) async {
      var laterTapped = false;
      var updateTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppUpdateDialog(
              prompt: const AppUpdatePrompt(
                config: AppUpdateConfig(
                  latestBuild: 3,
                  minBuild: 1,
                  downloadUrl: 'https://appdistribution.firebase.dev/i/test',
                  notes: 'https://example.com 修正内容',
                ),
                isForced: false,
              ),
              onUpdate: () async {
                updateTapped = true;
                return true;
              },
              onLater: () => laterTapped = true,
            ),
          ),
        ),
      );

      expect(find.text(AppStrings.t('update_available_title')), findsOneWidget);
      expect(find.text(AppStrings.t('update_action')), findsOneWidget);
      expect(find.text(AppStrings.t('update_later')), findsOneWidget);
      expect(find.text('https://example.com 修正内容'), findsOneWidget);

      await tester.tap(find.text(AppStrings.t('update_later')));
      expect(laterTapped, isTrue);

      await tester.tap(find.text(AppStrings.t('update_action')));
      await tester.pump();
      expect(updateTapped, isTrue);
    });

    testWidgets('hides Later button when forced update', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppUpdateDialog(
              prompt: const AppUpdatePrompt(
                config: AppUpdateConfig(
                  latestBuild: 5,
                  minBuild: 5,
                  downloadUrl: 'https://appdistribution.firebase.dev/i/test',
                  notes: '',
                ),
                isForced: true,
              ),
              onUpdate: () async => true,
            ),
          ),
        ),
      );

      expect(find.text(AppStrings.t('update_available_title')), findsOneWidget);
      expect(find.text(AppStrings.t('update_required_body')), findsOneWidget);
      expect(find.text(AppStrings.t('update_action')), findsOneWidget);
      expect(find.text(AppStrings.t('update_later')), findsNothing);
    });
  });
}
