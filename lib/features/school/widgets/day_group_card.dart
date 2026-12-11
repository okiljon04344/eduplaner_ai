import 'package:flutter/material.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/date_helper.dart';

/// Compact localized day header label (e.g. `12月2日（水）` in Japanese,
/// `12/2 (Ch)` / `12/2 (Wed)` in other locales). Does not require
/// `initializeDateFormatting`.
///
/// UZ: Ixcham mahalliylashtirilgan kun sarlavhasi (masalan, yaponchada
/// `12月2日（水）`, boshqa tillarda `12/2 (Ch)`). `initializeDateFormatting` ni talab qilmaydi.
String formatBoardDay(DateTime dt) {
  final w = DateHelper.getDayOfWeek(dt);
  if (AppStrings.currentLocale == 'ja') {
    return '${dt.month}月${dt.day}日（$w）';
  }
  return '${dt.month}/${dt.day} ($w)';
}

/// Visually distinct card grouping one day's bulletin-board items (or a
/// pinned urgent group) under a tinted date header with subtle dividers
/// between items.
///
/// UZ: Bir kunning e'lonlar doskasi elementlarini (yoki qadalgan shoshilinch
/// guruhni) ajralib turuvchi sana sarlavhasi va elementlar orasidagi chiziqlar
/// bilan jamlovchi karta.
class DayGroupCard extends StatelessWidget {
  final String label;
  final int count;
  final bool isToday;
  final Color? accentColor;
  final IconData icon;
  final bool compact;
  final EdgeInsetsGeometry margin;
  final List<Widget> children;

  const DayGroupCard({
    super.key,
    required this.label,
    required this.count,
    required this.children,
    this.isToday = false,
    this.accentColor,
    this.icon = Icons.calendar_today_rounded,
    this.compact = false,
    this.margin = const EdgeInsets.only(bottom: 12),
  });

  @override
  Widget build(BuildContext context) {
    final accent = accentColor ?? (isToday ? AppColors.primary : null);
    final accentFg = accentColor ?? (isToday ? AppColors.accentText : null);
    final borderColor =
        accent != null ? accent.withValues(alpha: 0.45) : AppColors.cardStroke;
    final headerBg = accent != null
        ? accent.withValues(alpha: AppColors.isDark ? 0.14 : 0.10)
        : AppColors.surfaceVar.withValues(alpha: AppColors.isDark ? 0.65 : 0.80);
    final hPad = compact ? 12.0 : 16.0;

    return Container(
      margin: margin,
      decoration: BoxDecoration(
        color: AppColors.cardSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: borderColor),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(19),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              color: headerBg,
              padding: EdgeInsets.symmetric(
                horizontal: hPad,
                vertical: compact ? 8 : 10,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Icon(
                          icon,
                          size: 14,
                          color: accentFg ?? AppColors.textSecondary,
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: accentFg ?? AppColors.textPrimary,
                            ),
                          ),
                        ),
                        if (isToday && accentColor == null) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.primary.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              AppStrings.t('due_today'),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: AppColors.accentText,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: (accent ?? AppColors.textMuted)
                          .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '$count',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: accentFg ?? AppColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Divider(
              height: 1,
              thickness: 1,
              color: borderColor.withValues(alpha: 0.65),
            ),
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: hPad,
                  endIndent: hPad,
                  color: AppColors.dividerSubtle,
                ),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}
