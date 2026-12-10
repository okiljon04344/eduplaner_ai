import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:toastification/toastification.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../auth/providers/auth_provider.dart';
import '../models/school.dart';
import '../school_providers.dart';

/// Server error message returned when a dangerous owner operation requires
/// recent authentication (`auth_time` within 1 hour).
const kReauthRequiredErrorMessage = 'REAUTH_REQUIRED';

/// Returns true if [error] indicates that the owner must re-authenticate
/// before retrying a dangerous operation.
bool isReauthRequiredError(Object error) {
  if (error is! FirebaseFunctionsException) return false;
  return error.code == 'failed-precondition' &&
      error.message == kReauthRequiredErrorMessage;
}

/// Attaches the currently selected school `domain` to a school Cloud Function
/// payload. Non-owner callers have this field ignored server-side.
Map<String, Object?> withSchoolDomain(WidgetRef ref, Map<String, Object?> payload) {
  final domain = ref.read(schoolDomainProvider);
  return {
    ...payload,
    if (domain != null && domain.isNotEmpty) 'domain': domain,
  };
}

/// Shows a re-authentication dialog when [error] is `REAUTH_REQUIRED`.
/// Returns true if the error was handled, false otherwise.
Future<bool> handleOwnerReauthError(
  BuildContext context,
  WidgetRef ref,
  Object error,
) async {
  if (!isReauthRequiredError(error) || !context.mounted) return false;

  final shouldReauth = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.bgLayer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(
        AppStrings.t('owner_reauth_title'),
        style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.textPrimary),
      ),
      content: Text(
        AppStrings.t('owner_reauth_body'),
        style: TextStyle(fontSize: 14, height: 1.5, color: AppColors.textSecondary),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(AppStrings.t('btn_cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(AppStrings.t('owner_reauth_action')),
        ),
      ],
    ),
  );

  if (shouldReauth != true || !context.mounted) return true;

  await ref.read(authNotifierProvider.notifier).signInWithGoogle();
  final authState = ref.read(authNotifierProvider);
  if (!context.mounted) return true;
  if (authState.hasError) {
    await ref.read(authNotifierProvider.notifier).signOut();
    if (context.mounted) context.go('/login');
    return true;
  }

  ref.read(ownerClaimRefreshProvider.notifier).state++;
  toastification.show(
    context: context,
    type: ToastificationType.success,
    style: ToastificationStyle.flat,
    title: Text(AppStrings.t('owner_refresh_role_done')),
    autoCloseDuration: const Duration(seconds: 3),
  );
  return true;
}

/// Opens a bottom sheet letting the owner choose which school to manage.
Future<void> showOwnerSchoolPickerSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.bgLayer,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => const _OwnerSchoolPickerSheet(),
  );
}

class _OwnerSchoolPickerSheet extends ConsumerWidget {
  const _OwnerSchoolPickerSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final schoolsAsync = ref.watch(allSchoolsProvider);
    final selectedDomain = ref.watch(schoolDomainProvider);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: AppColors.textMuted,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Text(
              AppStrings.t('owner_school_picker_title'),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 12),
            schoolsAsync.when(
              loading: () => const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (_, __) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  AppStrings.t('owner_school_picker_empty'),
                  style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                ),
              ),
              data: (schools) {
                if (schools.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      AppStrings.t('owner_school_picker_empty'),
                      style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                    ),
                  );
                }
                return ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 340),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: schools.length,
                    separatorBuilder: (_, __) => Divider(height: 1, color: AppColors.cardStroke),
                    itemBuilder: (ctx, i) {
                      final SchoolInfo school = schools[i];
                      final isSelected = school.domain == selectedDomain;
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                        leading: Icon(
                          isSelected ? Icons.check_circle_rounded : Icons.school_outlined,
                          color: isSelected ? AppColors.primary : AppColors.textSecondary,
                        ),
                        title: Text(
                          school.name.isNotEmpty ? school.name : school.domain,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        subtitle: Text(
                          school.domain,
                          style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                        ),
                        onTap: () async {
                          await ref.read(ownerSelectedDomainProvider.notifier).select(school.domain);
                          if (!ctx.mounted) return;
                          Navigator.of(ctx).pop();
                          toastification.show(
                            context: ctx,
                            type: ToastificationType.success,
                            style: ToastificationStyle.flat,
                            title: Text(AppStrings.t('owner_school_switched')),
                            autoCloseDuration: const Duration(seconds: 2),
                          );
                        },
                      );
                    },
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact school switcher chip shown in [TeacherScaffold] for owner accounts.
class OwnerSchoolChip extends ConsumerWidget {
  final bool expanded;
  const OwnerSchoolChip({super.key, this.expanded = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isOwner = ref.watch(isOwnerDevProvider).valueOrNull ?? false;
    if (!isOwner) return const SizedBox.shrink();

    final info = ref.watch(schoolInfoProvider).valueOrNull;
    final domain = ref.watch(schoolDomainProvider);
    final label = (info != null && info.name.isNotEmpty)
        ? info.name
        : (domain ?? AppStrings.t('owner_school_picker_none'));

    return Padding(
      padding: expanded
          ? const EdgeInsets.fromLTRB(4, 0, 4, 10)
          : const EdgeInsets.symmetric(horizontal: 6),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => showOwnerSchoolPickerSheet(context, ref),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.primary.withValues(alpha: 0.35)),
          ),
          child: Row(
            mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
            children: [
              const Icon(Icons.swap_horiz_rounded, size: 16, color: AppColors.primary),
              const SizedBox(width: 6),
              if (expanded)
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 120),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
              const SizedBox(width: 2),
              Icon(Icons.arrow_drop_down_rounded, size: 18, color: AppColors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}

/// Owner-only rows inside Settings: target school picker + token refresh button.
class OwnerSettingsControls extends ConsumerWidget {
  const OwnerSettingsControls({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isOwner = ref.watch(isOwnerDevProvider).valueOrNull ?? false;
    if (!isOwner) return const SizedBox.shrink();

    final info = ref.watch(schoolInfoProvider).valueOrNull;
    final domain = ref.watch(schoolDomainProvider);
    final selectedLabel = (info != null && info.name.isNotEmpty)
        ? '${info.name} ($domain)'
        : (domain ?? AppStrings.t('owner_school_picker_none'));

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Divider(height: 1, color: AppColors.dividerSubtle),
        InkWell(
          onTap: () => showOwnerSchoolPickerSheet(context, ref),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            child: Row(
              children: [
                const Icon(Icons.swap_horiz_rounded, size: 22, color: AppColors.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        AppStrings.t('owner_school_picker_title'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        selectedLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: AppColors.dividerSubtle),
        InkWell(
          onTap: () {
            ref.read(ownerClaimRefreshProvider.notifier).state++;
            toastification.show(
              context: context,
              type: ToastificationType.success,
              style: ToastificationStyle.flat,
              title: Text(AppStrings.t('owner_refresh_role_done')),
              autoCloseDuration: const Duration(seconds: 2),
            );
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            child: Row(
              children: [
                Icon(Icons.refresh_rounded, size: 22, color: AppColors.textSecondary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    AppStrings.t('owner_refresh_role'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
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
