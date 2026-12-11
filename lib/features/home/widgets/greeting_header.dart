import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/providers/clock_provider.dart';
import '../../../core/theme/app_colors.dart';
import '../../auth/providers/auth_provider.dart';
import '../../notifications/providers/notifications_provider.dart';

/// Home header: today's date, a time-of-day greeting, and a notification bell
/// displaying the live unread count badge (notices + schedule changes +
/// upcoming/recently-overdue deadlines; "99+" above 99).
///
/// UZ: Asosiy ekran sarlavhasi: bugungi sana, kun vaqtiga mos salomlashish va jonli o'qilmaganlar
/// sonini ko'rsatuvchi bildirishnoma qo'ng'iroqchasi (99 dan yuqorisi "99+").
class GreetingHeader extends ConsumerWidget {
  const GreetingHeader({super.key});

  static String greetingKey(DateTime now) => now.hour < 11
      ? 'home_greet_morning'
      : now.hour < 17
          ? 'home_greet_day'
          : 'home_greet_evening';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(currentUserProvider);
    final unreadCount = ref.watch(unreadNotificationCountProvider);
    final now = ref.watch(minuteTickProvider).valueOrNull ?? DateTime.now();
    final rawName = user?.name ?? '';
    final name = rawName.isNotEmpty ? rawName : AppStrings.t('home_guest');
    final badgeText = unreadCount > 99 ? '99+' : '$unreadCount';

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                DateFormat.MMMEd(AppStrings.currentLocale).format(now),
                style: TextStyle(fontSize: 13, height: 1.5, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 2),
              // One line; long names shrink instead of wrapping a lone 「ん」.
              // UZ: Bitta qator; uzun ismlar yolg'iz 「ん」ni keyingi qatorga tushirmasdan qisqaradi.
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  AppStrings.t(greetingKey(now), {'name': name}),
                  maxLines: 1,
                  style: TextStyle(fontSize: 24, height: 1.4, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Tooltip(
          message: AppStrings.t('home_notifications'),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => context.push('/notifications'),
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: AppColors.statGlassFill,
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.statGlassBorder),
                  ),
                  child: Icon(
                    Icons.notifications_none_rounded,
                    size: 22,
                    color: AppColors.textPrimary,
                  ),
                ),
                if (unreadCount > 0)
                  Positioned(
                    top: -2,
                    right: -2,
                    child: Container(
                      key: const ValueKey('unread-badge'),
                      constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.danger,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.background, width: 1.5),
                      ),
                      child: Text(
                        badgeText,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          height: 1.1,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
