import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';
import 'app_update_checker.dart';

/// Non-web stub: `/version.json` only exists on Flutter Web hosting.
Future<int?> fetchLiveWebBuildNumber() async => null;

/// Opens a validated Firebase App Distribution link externally on Android.
///
/// Refuses to launch any URL outside [kAllowedAppDistributionHosts].
Future<bool> performPlatformUpdate({
  required String downloadUrl,
  Future<bool> Function(Uri uri)? launcher,
}) async {
  if (!isAllowedDownloadUrl(downloadUrl)) {
    return false;
  }
  final uri = Uri.tryParse(downloadUrl.trim());
  if (uri == null) return false;
  try {
    final open = launcher ??
        (Uri target) => launchUrl(target, mode: LaunchMode.externalApplication);
    return await open(uri);
  } catch (_) {
    debugPrint('AppUpdate: failed to open download URL');
    return false;
  }
}
