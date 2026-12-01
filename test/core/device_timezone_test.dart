import 'package:edu_planner_ai/core/utils/device_timezone.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

Duration offsetAt(tz.Location l, int year, int month) => tz.TZDateTime.fromMillisecondsSinceEpoch(
        l, DateTime.utc(year, month, 1, 12).millisecondsSinceEpoch)
    .timeZoneOffset;

void main() {
  setUpAll(tzdata.initializeTimeZones);
  const h = Duration(hours: 1);

  test('a device on Japan time keeps Asia/Tokyo', () {
    expect(locationForOffsets(2026, h * 9, h * 9).name, 'Asia/Tokyo');
  });

  test('a device on Tashkent time (+5, no DST) gets a zone with that clock', () {
    final l = locationForOffsets(2026, h * 5, h * 5);
    expect(offsetAt(l, 2026, 1), h * 5);
    expect(offsetAt(l, 2026, 7), h * 5);
    expect(offsetAt(l, 2026, 10), offsetAt(tz.getLocation('Asia/Tashkent'), 2026, 10));
  });

  test('a device with daylight saving gets a zone that follows it', () {
    final l = locationForOffsets(2026, h * -5, h * -4);
    expect(offsetAt(l, 2026, 1), h * -5);
    expect(offsetAt(l, 2026, 7), h * -4);
  });

  test('offsets no zone has fall back to Asia/Tokyo', () {
    expect(locationForOffsets(2026, const Duration(minutes: 7), h * 3).name, 'Asia/Tokyo');
  });
}
