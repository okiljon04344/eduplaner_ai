import 'dart:js_interop';
import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;
import 'app_update_checker.dart';

/// Fetches `/version.json?t=<now>` bypassing HTTP caches so the app can verify
/// Firebase Hosting is already serving the new build before prompting.
Future<int?> fetchLiveWebBuildNumber() async {
  try {
    final ts = DateTime.now().millisecondsSinceEpoch;
    final url = '/version.json?t=$ts';
    final response = await web.window
        .fetch(url.toJS, web.RequestInit(cache: 'no-store'))
        .toDart;
    if (!response.ok) return null;
    final body = (await response.text().toDart).toDart;
    return parseVersionJsonBuild(body);
  } catch (_) {
    debugPrint('AppUpdate: failed to fetch version.json');
    return null;
  }
}

/// Unregisters active Service Workers, clears Cache Storage, and reloads the
/// page so mobile Safari / PWA clients reliably load the newly deployed bundle.
Future<bool> performPlatformUpdate({
  required String downloadUrl,
  Future<bool> Function(Uri uri)? launcher,
}) async {
  try {
    final sw = web.window.navigator.serviceWorker;
    final regs = (await sw.getRegistrations().toDart).toDart;
    for (final reg in regs) {
      try {
        await reg.unregister().toDart;
      } catch (_) {
        // Ignore individual SW unregister errors and proceed to reload.
      }
    }
  } catch (_) {
    // Service workers may be unavailable in private browsing or older browsers.
  }

  try {
    final cacheStorage = web.window.caches;
    final keys = (await cacheStorage.keys().toDart).toDart;
    for (final key in keys) {
      try {
        await cacheStorage.delete(key.toDart).toDart;
      } catch (_) {
        // Ignore individual cache delete errors and proceed to reload.
      }
    }
  } catch (_) {
    // Cache Storage may be unavailable in insecure or restricted contexts.
  }

  try {
    web.window.location.reload();
    return true;
  } catch (_) {
    debugPrint('AppUpdate: failed to reload web page');
    return false;
  }
}
