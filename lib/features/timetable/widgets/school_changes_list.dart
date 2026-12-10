import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:toastification/toastification.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/providers/clock_provider.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/date_helper.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../shared/widgets/pressable.dart';
import '../../notifications/models/notification_item.dart';
import '../../notifications/providers/notifications_provider.dart';
import '../../school/models/school.dart';
import '../../school/school_providers.dart';
import '../../school/widgets/day_group_card.dart';

/// Newest first; the server order isn't guaranteed and items without `at` go last.
///
/// UZ: Eng yangilari oldinda; server tartibi kafolatlanmagan va `at` maydoniga ega bo'lmagan elementlar oxirida bo'ladi.
List<SchoolChange> _newestFirst(List<SchoolChange> l) => [...l]..sort((a, b) {
    final x = a.at, y = b.at;
    if (x == null || y == null) return x == y ? 0 : (x == null ? 1 : -1);
    return y.compareTo(x);
  });

int _periodOrder(String key) =>
    int.tryParse(key.split(RegExp(r'\D')).first) ?? 99;

/// One calendar day's schedule changes.
///
/// UZ: Bitta taqvim kunining dars jadvali o'zgarishlari.
typedef ChangeDayGroup = ({
  String dateKey,
  DateTime? date,
  List<SchoolChange> items,
});

/// Groups schedule changes by their lesson `date` (`YYYY-MM-DD`).
/// Day groups are ordered by the newest change (`at`) within each day, and
/// changes within the same day are sorted by period order.
///
/// UZ: Jadval o'zgarishlarini dars sanasi (`YYYY-MM-DD`) bo'yicha guruhlaydi.
/// Kun guruhlari har bir kundagi eng yangi o'zgarish (`at`) bo'yicha, bir kun
/// ichidagi o'zgarishlar esa dars soati tartibida saralanadi.
List<ChangeDayGroup> groupChangesByDay(Iterable<SchoolChange> changes) {
  final ordered = _newestFirst(changes.toList());
  final buckets = <String, List<SchoolChange>>{};
  for (final c in ordered) {
    final key = c.date.trim();
    buckets.putIfAbsent(key, () => []).add(c);
  }
  return [
    for (final e in buckets.entries)
      (
        dateKey: e.key,
        date: DateTime.tryParse(e.key),
        items: [...e.value]
          ..sort((a, b) => _periodOrder(a.period).compareTo(_periodOrder(b.period))),
      ),
  ];
}

/// `M/d` for a `YYYY-MM-DD` change date; unparseable values pass through.
///
/// UZ: `YYYY-MM-DD` o'zgarish sanasi uchun `M/d`; tahlil qilib bo'lmaydigan qiymatlar o'z holicha o'tadi.
String _md(String date) {
  final d = DateTime.tryParse(date);
  return d == null ? date : '${d.month}/${d.day}';
}

/// The "last synced" footer line, or nothing without school data.
///
/// UZ: "Oxirgi sinxronlangan" quyi qator, yoki maktab ma'lumotlarisiz hech narsa.
class SchoolLastSyncLine extends ConsumerWidget {
  final EdgeInsetsGeometry padding;
  final TextAlign textAlign;
  const SchoolLastSyncLine(
      {super.key,
      this.padding = EdgeInsets.zero,
      this.textAlign = TextAlign.center});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final at = ref.watch(schoolInfoProvider).valueOrNull?.lastSyncAt;
    if (at == null || ref.watch(schoolClassProvider) == null) {
      return const SizedBox.shrink();
    }
    final time = DateFormat('M/d HH:mm').format(at.toLocal());
    return Padding(
      padding: padding,
      child: Text(
        AppStrings.t('school_last_sync', {'time': time}),
        textAlign: textAlign,
        style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: AppColors.textMuted),
      ),
    );
  }
}

/// 「最近の変更」 feed, grouped by day so each day's schedule changes stand out.
/// Sizes to its content; callers provide scrolling.
///
/// UZ: 「最近の変更」 lentasi, har bir kunning jadval o'zgarishlari ajralib ko'rinishi
/// uchun kun bo'yicha guruhlangan. O'z tarkibiga ko'ra o'lcham oladi; chaqiruvchilar
/// aylantirishni (scroll) ta'minlaydi.
class SchoolChangesList extends ConsumerWidget {
  final bool compact;
  const SchoolChangesList({super.key, this.compact = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Loading/error show only the title, so a slow load never flashes
    // "no changes".
    // UZ: Yuklash/xatolik faqat sarlavhani ko'rsatadi, shunda sekin yuklanish
    // hech qachon "o'zgarishlar yo'q" deb miltillab ko'rinmaydi.
    final changes = ref.watch(schoolChangesProvider).valueOrNull;
    final periods = ref.watch(schoolInfoProvider).valueOrNull?.periods ??
        const <SchoolPeriod>[];
    final today = ref.watch(todayProvider).valueOrNull ?? DateTime.now();
    final groups = groupChangesByDay(changes ?? const []);
    String periodLabel(String key) {
      for (final p in periods) {
        if (p.key == key) return p.label;
      }
      return key;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: EdgeInsets.only(bottom: compact ? 8 : 12),
          child: Row(
            children: [
              Icon(Icons.swap_horiz_rounded,
                  size: 18, color: AppColors.warningText),
              const SizedBox(width: 6),
              Expanded(
                child: Text(AppStrings.t('school_recent_changes'),
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary)),
              ),
              if (changes != null && changes.isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.warningLight,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '${changes.length}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: AppColors.warningText,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (changes != null && changes.isEmpty)
          Text(AppStrings.t('school_no_changes'),
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textMuted)),
        for (final g in groups)
          DayGroupCard(
            label: g.date != null ? formatBoardDay(g.date!) : g.dateKey,
            count: g.items.length,
            isToday: g.date != null && DateHelper.daysBetween(g.date!, today) == 0,
            compact: compact,
            margin: EdgeInsets.only(bottom: compact ? 10 : 12),
            children: [
              for (final c in g.items)
                _ChangeItemRow(
                  period: periodLabel(c.period),
                  subject: c.subject,
                  what: c.what,
                  compact: compact,
                ),
            ],
          ),
      ],
    );
  }
}

class _ChangeItemRow extends StatelessWidget {
  final String period;
  final String subject;
  final String what;
  final bool compact;

  const _ChangeItemRow({
    required this.period,
    required this.subject,
    required this.what,
    required this.compact,
  });

  (Color bg, Color fg) _whatColors() {
    if (what.contains('休講') || what.contains('削除')) {
      return (AppColors.dangerLight, AppColors.danger);
    }
    if (what.contains('→') || what.contains('教室')) {
      return (AppColors.warningLight, AppColors.warningText);
    }
    if (what.contains('補講') || what.contains('追加')) {
      return (AppColors.successLight, AppColors.successText);
    }
    return (AppColors.surfaceVar, AppColors.textSecondary);
  }

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = _whatColors();
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 12 : 14,
        vertical: compact ? 9 : 11,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (period.isNotEmpty) ...[
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 44),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.surfaceVar,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  period,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (subject.isNotEmpty)
                  Text(
                    subject,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                if (what.isNotEmpty) ...[
                  if (subject.isNotEmpty) const SizedBox(height: 4),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      what,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: fg,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Home banner: the newest unread schedule change, driven by Firestore
/// `users/{uid}/readStates`. Tapping marks unread changes read and opens the
/// full feed.
///
/// UZ: Asosiy ekran banneri: Firestore `users/{uid}/readStates` asosida eng yangi
/// o'qilmagan jadval o'zgarishi. Bosish o'qilgan deb belgilaydi va to'liq lentani ochadi.
class SchoolChangesBanner extends ConsumerWidget {
  const SchoolChangesBanner({super.key});

  Future<void> _open(
    BuildContext context,
    WidgetRef ref,
    List<SchoolChange> unreadChanges,
  ) async {
    final ok = await markChangesReadInFirestore(ref, unreadChanges);
    if (!ok && context.mounted) {
      toastification.show(
        context: context,
        type: ToastificationType.error,
        style: ToastificationStyle.flat,
        title: Text(AppStrings.t('notif_center_mark_read_error')),
        autoCloseDuration: const Duration(seconds: 3),
      );
    }
    if (!context.mounted) return;
    await showAppSheet<void>(
      context,
      (_) => const SafeArea(
        child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 20, 20, 24),
            child: SchoolChangesList()),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final readStatesAsync = ref.watch(readStatesProvider);
    if (!readStatesAsync.hasValue) {
      return const SizedBox.shrink();
    }
    final readStates =
        readStatesAsync.valueOrNull ?? const <String, ReadStateEntry>{};
    final changes =
        _newestFirst(ref.watch(schoolChangesProvider).valueOrNull ?? const []);
    final unread =
        changes.where((c) => !isChangeRead(c, readStates)).toList();
    if (unread.isEmpty) {
      return const SizedBox.shrink();
    }
    final newest = unread.first;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Pressable(
        child: Material(
          color: AppColors.warning.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => _open(context, ref, unread),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  const Icon(Icons.notifications_active_outlined,
                      size: 20, color: AppColors.warning),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(AppStrings.t('school_recent_changes'),
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: AppColors.textPrimary)),
                        const SizedBox(height: 2),
                        Text(
                            '${_md(newest.date)} ${newest.subject} ${newest.what}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 12, color: AppColors.textSecondary)),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
