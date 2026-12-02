import 'package:edu_planner_ai/core/services/notification_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('stableId is FNV-1a cut to 30 bits: fixed values, not String.hashCode', () {
    // Published FNV-1a 32-bit vectors, masked with 0x3fffffff.
    expect(NotificationService.stableId(''), 0x811c9dc5 & 0x3fffffff);
    expect(NotificationService.stableId('a'), 0xe40c292c & 0x3fffffff);
    expect(NotificationService.stableId('foobar'), 0xbf9cf968 & 0x3fffffff);
  });

  test('stableId leaves room for the +1 / +2 sibling reminders inside int32', () {
    for (final key in ['x', 'school_2026-12-01_3-4', 'Zk3mQ9pLr2vT8wYb1NcA', '課題']) {
      final id = NotificationService.stableId(key);
      expect(id, inInclusiveRange(0, 0x3fffffff));
      expect(id + 2, lessThan(0x7fffffff));
    }
  });
}
