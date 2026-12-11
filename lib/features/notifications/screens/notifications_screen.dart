import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:toastification/toastification.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/responsive.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/pressable.dart';
import '../../assignments/widgets/assignment_detail_sheet.dart';
import '../../school/widgets/school_notices_card.dart';
import '../models/notification_item.dart';
import '../providers/notifications_provider.dart';

/// Unified Notification Center displaying unread notices, schedule changes,
/// upcoming/recently-overdue assignment deadlines, and recently read items
/// (retained for 7 days under 「既読」).
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() =>
      _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  bool _markingAll = false;

  void _showWriteError() {
    if (!mounted) return;
    toastification.show(
      context: context,
      type: ToastificationType.error,
      style: ToastificationStyle.flat,
      title: Text(AppStrings.t('notif_center_mark_read_error')),
      autoCloseDuration: const Duration(seconds: 3),
    );
  }

  Future<void> _onMarkAllRead(List<AppNotificationItem> allItems) async {
    if (_markingAll) return;
    final confirmed = await showConfirmDialog(
      context,
      title: AppStrings.t('notif_center_mark_all_confirm_title'),
      message: AppStrings.t('notif_center_mark_all_confirm_msg'),
      confirmLabel: AppStrings.t('notif_center_mark_all_confirm_btn'),
      confirmColor: AppColors.primary,
    );
    if (!confirmed || !mounted) return;

    setState(() => _markingAll = true);
    final ok = await markAllNotificationsRead(ref, allItems);
    if (!mounted) return;
    setState(() => _markingAll = false);
    if (!ok) {
      _showWriteError();
    }
  }

  Future<void> _onTapItem(AppNotificationItem item) async {
    switch (item.kind) {
      case NotificationKind.notice:
        final notice = item.notice;
        if (notice == null) return;
        if (!item.isRead) {
          final ok = await markNoticeReadInFirestore(ref, notice);
          if (!mounted) return;
          if (!ok) _showWriteError();
        }
        await showAppSheet<void>(
          context,
          (_) => SafeArea(child: NoticeDetail(notice: notice)),
        );
      case NotificationKind.change:
        final change = item.change;
        if (change == null) return;
        if (!item.isRead) {
          final ok = await markChangesReadInFirestore(ref, [change]);
          if (!mounted) return;
          if (!ok) _showWriteError();
        }
        ref.read(shellTabIndexProvider.notifier).state = 1;
        final dateParam = Uri.encodeQueryComponent(change.date);
        context.go('/timetable?date=$dateParam');
      case NotificationKind.deadline:
        final assignment = item.assignment;
        if (assignment == null) return;
        await showAssignmentDetailSheet(context, ref, assignment);
    }
  }

  @override
  Widget build(BuildContext context) {
    final filter = ref.watch(notificationFilterProvider);
    final notificationsAsync = ref.watch(notificationsStreamProvider);
    final allItems = notificationsAsync.valueOrNull ?? const <AppNotificationItem>[];
    final hasMarkableUnread = allItems.any(
      (i) => !i.isRead && i.kind != NotificationKind.deadline,
    );

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        title: Text(
          AppStrings.t('home_notifications'),
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        actions: [
          if (hasMarkableUnread)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextButton(
                onPressed: _markingAll ? null : () => _onMarkAllRead(allItems),
                child: _markingAll
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        AppStrings.t('notif_center_mark_all_read'),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AppColors.accentText,
                        ),
                      ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: ResponsiveBody(
          maxWidth: 720,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _FilterRow(
                selected: filter,
                allItems: allItems,
                onSelected: (next) =>
                    ref.read(notificationFilterProvider.notifier).state = next,
              ),
              Expanded(
                child: notificationsAsync.when(
                  loading: () => const Center(
                    child: CircularProgressIndicator(color: AppColors.primary),
                  ),
                  error: (_, __) => _ErrorState(
                    onRetry: () {
                      ref.invalidate(readStatesProvider);
                      ref.invalidate(notificationsStreamProvider);
                    },
                  ),
                  data: (items) {
                    final filtered =
                        items.where((i) => i.matchesFilter(filter)).toList();
                    if (filtered.isEmpty) {
                      return const _EmptyState();
                    }
                    final unreadItems =
                        filtered.where((i) => !i.isRead).toList();
                    final readItems = filtered.where((i) => i.isRead).toList();

                    return ListView(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                      children: [
                        for (final item in unreadItems)
                          _NotificationCard(
                            item: item,
                            onTap: () => _onTapItem(item),
                          ),
                        if (readItems.isNotEmpty) ...[
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              4,
                              unreadItems.isEmpty ? 6 : 16,
                              4,
                              8,
                            ),
                            child: Row(
                              children: [
                                Text(
                                  AppStrings.t('notif_center_read_section'),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.textMuted,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Container(
                                    height: 1,
                                    color: AppColors.dividerSubtle,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          for (final item in readItems)
                            _NotificationCard(
                              item: item,
                              onTap: () => _onTapItem(item),
                            ),
                        ],
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterRow extends StatelessWidget {
  final NotificationFilter selected;
  final List<AppNotificationItem> allItems;
  final ValueChanged<NotificationFilter> onSelected;

  const _FilterRow({
    required this.selected,
    required this.allItems,
    required this.onSelected,
  });

  int _unreadCountFor(NotificationFilter f) =>
      allItems.where((i) => !i.isRead && i.matchesFilter(f)).length;

  String _labelFor(NotificationFilter f) => switch (f) {
        NotificationFilter.all => AppStrings.t('board_cat_all'),
        NotificationFilter.notice => AppStrings.t('notice_title'),
        NotificationFilter.change => AppStrings.t('notif_center_filter_change'),
        NotificationFilter.deadline =>
          AppStrings.t('notif_center_filter_deadline'),
      };

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
      child: Row(
        children: [
          for (final f in NotificationFilter.values) ...[
            _FilterChipItem(
              label: _labelFor(f),
              count: _unreadCountFor(f),
              selected: selected == f,
              onTap: () => onSelected(f),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }
}

class _FilterChipItem extends StatelessWidget {
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  const _FilterChipItem({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final textLabel = count > 0 ? '$label ($count)' : label;
    return ChoiceChip(
      label: Text(
        textLabel,
        style: TextStyle(
          fontSize: 13,
          fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
          color: selected ? AppColors.onPrimary : AppColors.textPrimary,
        ),
      ),
      selected: selected,
      onSelected: (_) => onTap(),
      selectedColor: AppColors.primary,
      backgroundColor: AppColors.cardSurface,
      side: BorderSide(
        color: selected ? AppColors.primary : AppColors.cardStroke,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      showCheckmark: false,
    );
  }
}

class _NotificationCard extends StatelessWidget {
  final AppNotificationItem item;
  final VoidCallback onTap;

  const _NotificationCard({
    required this.item,
    required this.onTap,
  });

  (IconData icon, Color fg, Color bg) _visualStyle() {
    if (item.isRead) {
      return switch (item.kind) {
        NotificationKind.notice => (
            Icons.campaign_outlined,
            AppColors.textMuted,
            AppColors.surfaceVar,
          ),
        NotificationKind.change => (
            Icons.swap_horiz_rounded,
            AppColors.textMuted,
            AppColors.surfaceVar,
          ),
        NotificationKind.deadline => (
            Icons.event_note_outlined,
            AppColors.textMuted,
            AppColors.surfaceVar,
          ),
      };
    }
    return switch (item.kind) {
      NotificationKind.notice => item.isUrgent
          ? (
              Icons.campaign_rounded,
              AppColors.danger,
              AppColors.dangerLight,
            )
          : (
              Icons.campaign_rounded,
              AppColors.accentText,
              AppColors.successLight,
            ),
      NotificationKind.change => (
          Icons.swap_horiz_rounded,
          AppColors.warningText,
          AppColors.warningLight,
        ),
      NotificationKind.deadline => item.isOverdue || item.daysUntilDue == 0
          ? (
              Icons.warning_amber_rounded,
              AppColors.danger,
              AppColors.dangerLight,
            )
          : (
              Icons.event_note_rounded,
              AppColors.physText,
              AppColors.physFill,
            ),
    };
  }

  String _formatTimestamp(DateTime? dt) {
    if (dt == null) return '';
    return DateFormat('M/d HH:mm').format(dt.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final (icon, iconFg, iconBg) = _visualStyle();
    final isRead = item.isRead;
    final days = item.daysUntilDue;
    final tsText = _formatTimestamp(item.timestamp);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Pressable(
        child: Material(
          color: isRead
              ? AppColors.cardSurface.withValues(alpha: 0.65)
              : AppColors.cardSurface,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: isRead
                      ? AppColors.dividerSubtle
                      : (item.isOverdue || item.isUrgent)
                          ? AppColors.danger.withValues(alpha: 0.45)
                          : AppColors.cardStroke,
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: iconBg,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(icon, size: 20, color: iconFg),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (!isRead && item.isUrgent) const UrgentBadge(),
                            if (!isRead && item.isEditedUnread)
                              _StatusPill(
                                label: AppStrings.t('notif_center_edited_badge'),
                                fg: AppColors.warningText,
                                bg: AppColors.warningLight,
                              ),
                            if (item.kind == NotificationKind.deadline &&
                                days != null)
                              _StatusPill(
                                label: days < 0
                                    ? AppStrings.t('due_overdue')
                                    : days == 0
                                        ? AppStrings.t('notif_center_due_today')
                                        : AppStrings.t(
                                            'due_days_later',
                                            {'n': days},
                                          ),
                                fg: days <= 0
                                    ? AppColors.danger
                                    : AppColors.warningText,
                                bg: days <= 0
                                    ? AppColors.dangerLight
                                    : AppColors.warningLight,
                              ),
                          ],
                        ),
                        if ((!isRead && (item.isUrgent || item.isEditedUnread)) ||
                            (item.kind == NotificationKind.deadline &&
                                days != null))
                          const SizedBox(height: 5),
                        Text(
                          item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight:
                                isRead ? FontWeight.w500 : FontWeight.w800,
                            color: isRead
                                ? AppColors.textMuted
                                : AppColors.textPrimary,
                          ),
                        ),
                        if (item.subtitle.isNotEmpty || tsText.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            [item.subtitle, tsText]
                                .where((s) => s.isNotEmpty)
                                .join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: isRead
                                  ? AppColors.textMuted
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!isRead)
                        Container(
                          width: 8,
                          height: 8,
                          margin: const EdgeInsets.only(bottom: 6),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: (item.isOverdue || item.isUrgent)
                                ? AppColors.danger
                                : AppColors.primary,
                          ),
                        ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: AppColors.textMuted,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final String label;
  final Color fg;
  final Color bg;

  const _StatusPill({
    required this.label,
    required this.fg,
    required this.bg,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          color: fg,
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: AppColors.surfaceVar,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.notifications_none_rounded,
                size: 32,
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              AppStrings.t('notif_center_empty_title'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              AppStrings.t('notif_center_empty_subtitle'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  final VoidCallback onRetry;

  const _ErrorState({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              size: 40,
              color: AppColors.danger,
            ),
            const SizedBox(height: 12),
            Text(
              AppStrings.t('notif_center_load_error'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text(AppStrings.t('notif_center_retry')),
            ),
          ],
        ),
      ),
    );
  }
}
