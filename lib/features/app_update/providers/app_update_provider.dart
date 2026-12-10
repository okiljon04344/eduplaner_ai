import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../app_update_checker.dart';
import '../app_update_platform.dart';

/// Returns `'web'` on Flutter Web, `'android'` on Android, or `null` on other
/// platforms where in-app update prompts are not configured.
String? currentUpdatePlatform() {
  if (kIsWeb) return 'web';
  if (defaultTargetPlatform == TargetPlatform.android) return 'android';
  return null;
}

/// Fetches and evaluates app update configuration safely.
///
/// Every external dependency is injectable for unit testing. All failures are
/// caught and return `null` so an error never blocks app usage or displays a
/// false update dialog.
class AppUpdateService {
  final int Function() currentBuildGetter;
  final String? Function() platformGetter;
  final Future<Map<String, dynamic>?> Function(String platform) configFetcher;
  final Future<int?> Function() webBuildFetcher;
  final Future<bool> Function(String downloadUrl) updateApplier;

  AppUpdateService({
    this.currentBuildGetter = _defaultBuildGetter,
    this.platformGetter = currentUpdatePlatform,
    Future<Map<String, dynamic>?> Function(String platform)? configFetcher,
    this.webBuildFetcher = fetchLiveWebBuildNumber,
    this.updateApplier = _defaultApplyUpdate,
  }) : configFetcher = configFetcher ?? _defaultConfigFetcher;

  static int _defaultBuildGetter() => kEmbeddedAppBuild;

  static Future<Map<String, dynamic>?> _defaultConfigFetcher(
      String platform) async {
    final doc = await FirebaseFirestore.instance
        .collection('app_config')
        .doc(platform)
        .get();
    return doc.exists ? doc.data() : null;
  }

  static Future<bool> _defaultApplyUpdate(String downloadUrl) =>
      performPlatformUpdate(downloadUrl: downloadUrl);

  Future<AppUpdatePrompt?> check({int? dismissedBuild}) async {
    try {
      final currentBuild = currentBuildGetter();
      if (currentBuild <= 0) return null;

      final platform = platformGetter();
      if (platform == null || (platform != 'android' && platform != 'web')) {
        return null;
      }

      final isWeb = platform == 'web';
      final raw = await configFetcher(platform);
      final config = AppUpdateConfig.tryParse(raw, isWeb: isWeb);
      if (config == null) return null;

      int? liveWebBuild;
      if (isWeb &&
          (currentBuild < config.latestBuild ||
              currentBuild < config.minBuild)) {
        liveWebBuild = await webBuildFetcher();
      }

      return evaluateAppUpdate(
        currentBuild: currentBuild,
        config: config,
        isWeb: isWeb,
        dismissedBuild: dismissedBuild,
        liveWebBuild: liveWebBuild,
      );
    } catch (_) {
      debugPrint('AppUpdateService.check failed');
      return null;
    }
  }

  Future<bool> applyUpdate(String downloadUrl) async {
    try {
      return await updateApplier(downloadUrl);
    } catch (_) {
      debugPrint('AppUpdateService.applyUpdate failed');
      return false;
    }
  }
}

/// In-memory session state for update prompts.
@immutable
class AppUpdateState {
  final AppUpdatePrompt? prompt;
  final int? dismissedBuild;

  const AppUpdateState({
    this.prompt,
    this.dismissedBuild,
  });
}

/// Manages periodic/lifecycle update checks and session-scoped dismissal.
class AppUpdateNotifier extends Notifier<AppUpdateState> {
  bool _checking = false;

  @override
  AppUpdateState build() => const AppUpdateState();

  /// Checks Firestore (and `/version.json` on Web) for a newer build.
  Future<void> checkForUpdate() async {
    if (_checking) return;
    _checking = true;
    try {
      final service = ref.read(appUpdateServiceProvider);
      final nextPrompt = await service.check(
        dismissedBuild: state.dismissedBuild,
      );
      state = AppUpdateState(
        prompt: nextPrompt,
        dismissedBuild: state.dismissedBuild,
      );
    } catch (_) {
      debugPrint('AppUpdateNotifier.checkForUpdate failed');
    } finally {
      _checking = false;
    }
  }

  /// Dismisses an optional update prompt for the remainder of this session.
  /// Ignored when the update is mandatory (`isForced == true`).
  void dismissLater() {
    final current = state.prompt;
    if (current == null || current.isForced) return;
    state = AppUpdateState(
      prompt: null,
      dismissedBuild: current.config.latestBuild,
    );
  }

  /// Runs the platform update action (App Distribution URL on Android, cache-
  /// busting reload on Web).
  Future<bool> applyUpdate() async {
    final current = state.prompt;
    if (current == null) return false;
    final service = ref.read(appUpdateServiceProvider);
    return service.applyUpdate(current.config.downloadUrl);
  }
}

final appUpdateServiceProvider = Provider<AppUpdateService>(
  (_) => AppUpdateService(),
);

final appUpdateProvider =
    NotifierProvider<AppUpdateNotifier, AppUpdateState>(AppUpdateNotifier.new);
