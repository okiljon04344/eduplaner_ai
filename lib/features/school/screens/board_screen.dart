import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/providers/clock_provider.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/date_helper.dart';
import '../../../core/utils/responsive.dart';
import '../../notifications/models/notification_item.dart';
import '../../notifications/providers/notifications_provider.dart';
import '../../timetable/widgets/school_changes_list.dart';
import '../models/school_notice.dart';
import '../school_providers.dart';
import '../widgets/day_group_card.dart';
import '../widgets/school_load_error_banner.dart';
import '../widgets/school_notices_card.dart';

/// Urgent notices first (pinned), then newest first. Notices whose server
/// time is still pending sort as newest.
///
/// UZ: Avval shoshilinch bildirishnomalar (qadalgan), keyin eng yangilari. Server vaqti
/// hali kutilayotgan bildirishnomalar eng yangi sifatida saralanadi.
List<SchoolNotice> sortBoard(Iterable<SchoolNotice> notices) => [...notices]..sort((a, b) {
    if (a.urgent != b.urgent) return a.urgent ? -1 : 1;
    final x = a.createdAt, y = b.createdAt;
    if (x == null || y == null) return x == y ? 0 : (x == null ? -1 : 1);
    return y.compareTo(x);
  });

/// One calendar day's notices. [day] is null only when `today` was not provided
/// and the notice's server timestamp is still pending.
///
/// UZ: Bitta taqvim kunining bildirishnomalari.
typedef NoticeDayGroup = ({
  DateTime? day,
  List<SchoolNotice> items,
});

/// Groups [notices] by local calendar day (newest day first, newest notice
/// first within each day). Pending (`createdAt == null`) notices attach to
/// [today] when supplied, else lead the list.
///
/// UZ: [notices] ro'yxatini mahalliy taqvim kuni bo'yicha guruhlaydi (eng yangi kun
/// oldinda, kun ichida eng yangi bildirishnoma oldinda).
List<NoticeDayGroup> groupNoticesByDay(
  Iterable<SchoolNotice> notices, {
  DateTime? today,
}) {
  final ordered = [...notices]..sort((a, b) {
      final x = a.createdAt, y = b.createdAt;
      if (x == null || y == null) return x == y ? 0 : (x == null ? -1 : 1);
      return y.compareTo(x);
    });
  final todayDay =
      today == null ? null : DateTime(today.year, today.month, today.day);
  final buckets = <String, List<SchoolNotice>>{};
  final dates = <String, DateTime?>{};
  for (final n in ordered) {
    final dt = n.createdAt?.toLocal();
    final day =
        dt == null ? todayDay : DateTime(dt.year, dt.month, dt.day);
    final key = day == null ? '' : DateHelper.dayKey(day);
    buckets.putIfAbsent(key, () => []).add(n);
    dates[key] = day;
  }
  final keys = buckets.keys.toList()
    ..sort((a, b) {
      if (a.isEmpty || b.isEmpty) return a == b ? 0 : (a.isEmpty ? -1 : 1);
      return b.compareTo(a);
    });
  return [
    for (final k in keys) (day: dates[k], items: buckets[k]!),
  ];
}

/// 掲示板: every notice teachers sent to the student's class. Read-only for
/// students — no replies or comments by design. Filter by category, and by
/// subject when opened from a timetable lesson.
///
/// UZ: 掲示板: o'qituvchilar talabaning sinfiga yuborgan har bir bildirishnoma. Talabalar uchun
/// faqat o'qish rejimida — loyihalashtirilishiga ko'ra javoblar yoki izohlar yo'q. Kategoriya bo'yicha,
/// va dars jadvali darsidan ochilganda fan bo'yicha filtrlash.
class BoardScreen extends ConsumerStatefulWidget {
  /// Subject tag to pre-filter on (the lesson that was tapped), or null.
  ///
  /// UZ: Oldindan filtrlash uchun fan tegi (bosilgan dars) yoki null.
  final String? subject;
  const BoardScreen({super.key, this.subject});

  @override
  ConsumerState<BoardScreen> createState() => _BoardScreenState();
}

class _BoardScreenState extends ConsumerState<BoardScreen> {
  NoticeCategory? _category;
  late String? _subject = () {
    final trimmed = (widget.subject ?? '').trim();
    return trimmed.isEmpty ? null : trimmed;
  }();

  @override
  Widget build(BuildContext context) {
    final readStates =
        ref.watch(readStatesProvider).valueOrNull ?? const <String, ReadStateEntry>{};
    final today = ref.watch(todayProvider).valueOrNull ?? DateTime.now();
    final subject = _subject;
    final notices = sortBoard(ref.watch(myNoticesProvider).where((n) =>
        (_category == null || n.category == _category) && (subject == null || n.hasSubject(subject))));
    final urgentNotices = notices.where((n) => n.urgent).toList();
    final dayGroups = groupNoticesByDay(
      notices.where((n) => !n.urgent),
      today: today,
    );
    // The synced 休講/変更 feed is per class, not per subject.
    // UZ: Sinxronlangan 休講/変更 lentasi har bir fan bo'yicha emas, balki har bir sinf bo'yicha.
    final showChanges = subject == null && (_category == null || _category == NoticeCategory.change);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        title: Text(AppStrings.t('board_title')),
      ),
      body: SafeArea(
        child: ResponsiveBody(
          maxWidth: 720,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              const SchoolLoadErrorBanner(margin: EdgeInsets.only(bottom: 12)),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final c in <NoticeCategory?>[null, ...NoticeCategory.values])
                    ChoiceChip(
                      label: Text(c == null ? AppStrings.t('board_cat_all') : c.label),
                      selected: _category == c,
                      onSelected: (_) => setState(() => _category = c),
                    ),
                  if (subject != null)
                    InputChip(
                      label: Text(AppStrings.t('board_subject_only', {'subject': subject})),
                      onDeleted: () => setState(() => _subject = null),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (showChanges) ...[
                const SchoolChangesList(compact: true),
                const SizedBox(height: 12),
              ],
              if (showChanges || notices.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Icon(Icons.campaign_outlined,
                          size: 18, color: AppColors.accentText),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          AppStrings.t('notice_title'),
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                      if (notices.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.successLight,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            '${notices.length}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: AppColors.accentText,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              if (notices.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Text(AppStrings.t('board_empty'),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
                )
              else ...[
                if (urgentNotices.isNotEmpty)
                  DayGroupCard(
                    label: AppStrings.t('notice_urgent'),
                    count: urgentNotices.length,
                    accentColor: AppColors.danger,
                    icon: Icons.priority_high_rounded,
                    children: [
                      for (final n in urgentNotices)
                        NoticeRow(
                          notice: n,
                          unread: !isNoticeRead(n, readStates),
                          showDateInTime: true,
                        ),
                    ],
                  ),
                for (final g in dayGroups)
                  DayGroupCard(
                    label: switch (g.day) {
                      final d? => formatBoardDay(d),
                      null => AppStrings.t('due_today'),
                    },
                    count: g.items.length,
                    isToday: switch (g.day) {
                      final d? => DateHelper.daysBetween(d, today) == 0,
                      null => true,
                    },
                    children: [
                      for (final n in g.items)
                        NoticeRow(
                          notice: n,
                          unread: !isNoticeRead(n, readStates),
                          showDateInTime: false,
                        ),
                    ],
                  ),
              ],
              const SchoolLastSyncLine(padding: EdgeInsets.only(top: 8)),
            ],
          ),
        ),
      ),
    );
  }
}
