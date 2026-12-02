import 'package:timezone/timezone.dart' as tz;

/// A tz database location whose clock agrees with the device's: reminders
/// are scheduled in `tz.local`, so with a fixed Asia/Tokyo a student in
/// Tashkent got the 7:00 digest at 3:00.
///
/// Dart exposes the device's UTC offset but not its zone name, so the zone
/// is matched by its offsets in January and July of [year] (that pair also
/// captures daylight saving). Asia/Tokyo is preferred when it fits.
// ponytail: zones with the same two offsets but different DST switch dates
// are told apart only by a platform call; use flutter_timezone if a user in
// such a zone reports reminders an hour off around the switch.
///
/// UZ: Soati qurilmaniki bilan mos keladigan tz bazasi joylashuvi: eslatmalar `tz.local`
/// da rejalashtiriladi, shuning uchun qat'iy Asia/Tokyo bilan Toshkentdagi talaba 7:00
/// dagi xulosani 3:00 da olardi.
///
/// Dart qurilmaning UTC siljishini beradi, lekin zona nomini bermaydi, shuning uchun zona
/// [year] ning yanvar va iyul oylaridagi siljishlari bo'yicha topiladi (bu juftlik yozgi
/// vaqtni ham qamraydi). Mos kelsa Asia/Tokyo afzal ko'riladi.
// UZ: ponytail: ikkala siljishi bir xil, lekin yozgi vaqtga o'tish sanasi boshqa zonalarni
// faqat platforma chaqiruvi ajrata oladi; shunday zonadagi foydalanuvchi o'tish paytida
// eslatmalar bir soatga adashganini aytsa, flutter_timezone ishlating.
tz.Location locationForOffsets(int year, Duration january, Duration july) {
  final probes = {
    DateTime.utc(year, 1, 1, 12).millisecondsSinceEpoch: january,
    DateTime.utc(year, 7, 1, 12).millisecondsSinceEpoch: july,
  };
  bool fits(tz.Location l) => probes.entries
      .every((p) => tz.TZDateTime.fromMillisecondsSinceEpoch(l, p.key).timeZoneOffset == p.value);
  final tokyo = tz.getLocation('Asia/Tokyo');
  if (fits(tokyo)) return tokyo;
  return tz.timeZoneDatabase.locations.values.firstWhere(fits, orElse: () => tokyo);
}

/// [locationForOffsets] for this device, this year.
///
/// UZ: Shu qurilma va shu yil uchun [locationForOffsets].
tz.Location deviceLocation() {
  final year = DateTime.now().year;
  return locationForOffsets(
    year,
    DateTime.utc(year, 1, 1, 12).toLocal().timeZoneOffset,
    DateTime.utc(year, 7, 1, 12).toLocal().timeZoneOffset,
  );
}
