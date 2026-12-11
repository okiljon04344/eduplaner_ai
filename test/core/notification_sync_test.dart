import 'package:edu_planner_ai/core/services/notification_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  final cancelled = <int>[];

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    cancelled.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'cancel') cancelled.add((call.arguments as Map)['id'] as int);
      if (call.method == 'canScheduleExactNotifications') return true;
      return null;
    });
    NotificationService.initializedForTest = true;
  });

  tearDown(() {
    NotificationService.initializedForTest = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  final morningIds = [for (var w = 1; w <= 7; w++) NotificationService.morningReminderId(w)];

  test('a sync that knows only assignments leaves the 7:00 class digests alone', () async {
    await NotificationService.syncAllReminders(assignments: const []);
    expect(cancelled.where(morningIds.contains), isEmpty);
  });

  test('a sync told the user has no classes clears the 7:00 digests', () async {
    await NotificationService.syncAllReminders(classes: const []);
    expect(cancelled.where(morningIds.contains).toSet(), morningIds.toSet());
  });
}
