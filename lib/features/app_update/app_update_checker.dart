import 'dart:convert';
import 'package:flutter/widgets.dart';

/// Build number embedded at compile time via `--dart-define=APP_BUILD=<n>`.
///
/// `0` means a local development build — update checks are skipped so local
/// development is never blocked by production version flags.
const int kEmbeddedAppBuild = int.fromEnvironment('APP_BUILD');

/// Maximum number of user-visible characters kept from `app_config.notes`.
const int kMaxUpdateNotesLength = 200;

/// Official Firebase App Distribution host allowlist for Android update links.
///
/// - `appdistribution.firebase.dev`: console-generated tester invite links
///   (`https://appdistribution.firebase.dev/i/<invite_id>`).
/// - `appdistribution.firebase.google.com`: tester portal & per-release links
///   (`https://appdistribution.firebase.google.com/testerapps/...`).
const Set<String> kAllowedAppDistributionHosts = <String>{
  'appdistribution.firebase.dev',
  'appdistribution.firebase.google.com',
};

/// Returns true only when [url] is an `https://` URL targeting an official
/// Firebase App Distribution host with no embedded credentials (`userInfo`).
bool isAllowedDownloadUrl(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return false;
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return false;
  if (uri.scheme.toLowerCase() != 'https') return false;
  if (uri.userInfo.isNotEmpty) return false;
  if (uri.host.isEmpty) return false;
  return kAllowedAppDistributionHosts.contains(uri.host.toLowerCase());
}

/// Sanitizes release notes into plain text truncated to [kMaxUpdateNotesLength]
/// grapheme clusters.
String sanitizeUpdateNotes(Object? raw) {
  if (raw is! String) return '';
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  return trimmed.characters.take(kMaxUpdateNotesLength).toString();
}

/// Validated `app_config/{platform}` payload.
@immutable
class AppUpdateConfig {
  final int latestBuild;
  final int minBuild;
  final String downloadUrl;
  final String notes;

  const AppUpdateConfig({
    required this.latestBuild,
    required this.minBuild,
    required this.downloadUrl,
    required this.notes,
  });

  /// Parses and validates raw Firestore data from `app_config/{platform}`.
  ///
  /// Returns `null` when any field has an invalid type or value (e.g. negative
  /// builds, non-int builds, `minBuild > latestBuild`, or an Android
  /// `downloadUrl` pointing outside [kAllowedAppDistributionHosts]).
  static AppUpdateConfig? tryParse(
    Map<String, dynamic>? raw, {
    required bool isWeb,
  }) {
    if (raw == null) return null;

    final rawLatest = raw['latestBuild'];
    final rawMin = raw['minBuild'];
    if (rawLatest is! int || rawMin is! int) return null;
    if (rawLatest < 0 || rawMin < 0) return null;
    if (rawMin > rawLatest) return null;

    final rawUrl = raw['downloadUrl'];
    if (rawUrl != null && rawUrl is! String) return null;
    final trimmedUrl = (rawUrl is String) ? rawUrl.trim() : '';

    final String validatedUrl;
    if (isWeb) {
      validatedUrl = '';
    } else {
      // Android updates must always have a validated App Distribution URL; an
      // empty or disallowed URL would leave a forced-update user unable to
      // update or dismiss the dialog.
      if (trimmedUrl.isEmpty || !isAllowedDownloadUrl(trimmedUrl)) {
        return null;
      }
      validatedUrl = trimmedUrl;
    }

    final rawNotes = raw['notes'];
    if (rawNotes != null && rawNotes is! String) return null;

    return AppUpdateConfig(
      latestBuild: rawLatest,
      minBuild: rawMin,
      downloadUrl: validatedUrl,
      notes: sanitizeUpdateNotes(rawNotes),
    );
  }
}

/// Outcome of an update check when the user should be prompted.
@immutable
class AppUpdatePrompt {
  final AppUpdateConfig config;
  final bool isForced;

  const AppUpdatePrompt({
    required this.config,
    required this.isForced,
  });
}

/// Pure decision function shared by Android and Web.
///
/// Returns `null` when no prompt should be displayed:
/// - `currentBuild <= 0` (development build without `APP_BUILD`)
/// - `config == null` (missing or malformed `app_config`)
/// - On Android when `downloadUrl` is empty or outside [kAllowedAppDistributionHosts]
/// - On Web when `/version.json` is unreadable (`liveWebBuild == null`) or
///   still older than `config.latestBuild` (Firebase Hosting not yet updated)
/// - Already up to date, or optional update already dismissed for this build
///   in the current session
AppUpdatePrompt? evaluateAppUpdate({
  required int currentBuild,
  required AppUpdateConfig? config,
  required bool isWeb,
  int? dismissedBuild,
  int? liveWebBuild,
}) {
  if (currentBuild <= 0 || config == null) return null;

  if (!isWeb && !isAllowedDownloadUrl(config.downloadUrl)) {
    return null;
  }

  if (isWeb) {
    if (liveWebBuild == null || liveWebBuild < config.latestBuild) {
      return null;
    }
  }

  if (currentBuild < config.minBuild) {
    return AppUpdatePrompt(config: config, isForced: true);
  }

  if (currentBuild < config.latestBuild) {
    if (dismissedBuild == config.latestBuild) return null;
    return AppUpdatePrompt(config: config, isForced: false);
  }

  return null;
}

/// Parses `build_number` from Flutter Web's `version.json` response body.
int? parseVersionJsonBuild(String body) {
  try {
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) return null;
    final raw = decoded['build_number'];
    if (raw is int) return raw >= 0 ? raw : null;
    if (raw is String) {
      final parsed = int.tryParse(raw.trim());
      return (parsed != null && parsed >= 0) ? parsed : null;
    }
    return null;
  } catch (_) {
    return null;
  }
}
