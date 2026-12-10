import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:toastification/toastification.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../app_update_checker.dart';
import '../providers/app_update_provider.dart';

/// Hosts the shared Android/Web update dialog above the entire router tree so
/// every screen (including login and teacher screens) displays it uniformly.
class AppUpdateOverlayHost extends ConsumerWidget {
  final Widget child;
  final bool suppress;

  const AppUpdateOverlayHost({
    super.key,
    required this.child,
    this.suppress = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prompt = suppress ? null : ref.watch(appUpdateProvider).prompt;
    if (prompt == null) return child;

    return PopScope(
      canPop: !prompt.isForced,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !prompt.isForced) {
          ref.read(appUpdateProvider.notifier).dismissLater();
        }
      },
      child: Stack(
        children: [
          child,
          Positioned.fill(
            child: ModalBarrier(
              color: Colors.black54,
              dismissible: !prompt.isForced,
              onDismiss: prompt.isForced
                  ? null
                  : () => ref.read(appUpdateProvider.notifier).dismissLater(),
            ),
          ),
          Positioned.fill(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: AppUpdateDialog(
                  prompt: prompt,
                  onUpdate: () =>
                      ref.read(appUpdateProvider.notifier).applyUpdate(),
                  onLater: prompt.isForced
                      ? null
                      : () =>
                          ref.read(appUpdateProvider.notifier).dismissLater(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Common update prompt dialog used on both Android and Web.
class AppUpdateDialog extends StatefulWidget {
  final AppUpdatePrompt prompt;
  final Future<bool> Function() onUpdate;
  final VoidCallback? onLater;

  const AppUpdateDialog({
    super.key,
    required this.prompt,
    required this.onUpdate,
    this.onLater,
  });

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog> {
  bool _busy = false;

  Future<void> _handleUpdate() async {
    if (_busy) return;
    setState(() => _busy = true);
    final ok = await widget.onUpdate();
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) {
      toastification.show(
        context: context,
        type: ToastificationType.error,
        style: ToastificationStyle.flat,
        title: Text(AppStrings.t('update_open_failed')),
        autoCloseDuration: const Duration(seconds: 3),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final prompt = widget.prompt;
    final notes = prompt.config.notes;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: Material(
        color: AppColors.bgLayer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: AppColors.border),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.system_update_rounded,
                      color: AppColors.primary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      AppStrings.t('update_available_title'),
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        fontFamily: 'Plus Jakarta Sans',
                        fontFamilyFallback: const ['NotoSansJP'],
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                AppStrings.t(
                  prompt.isForced
                      ? 'update_required_body'
                      : 'update_available_body',
                ),
                style: TextStyle(
                  fontSize: 14,
                  height: 1.5,
                  color: AppColors.textSecondary,
                  fontFamily: 'Plus Jakarta Sans',
                  fontFamilyFallback: const ['NotoSansJP'],
                ),
              ),
              if (notes.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.bgInput,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Text(
                    notes,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.45,
                      color: AppColors.textPrimary,
                      fontFamily: 'Plus Jakarta Sans',
                      fontFamilyFallback: const ['NotoSansJP'],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (!prompt.isForced && widget.onLater != null) ...[
                    TextButton(
                      onPressed: _busy ? null : widget.onLater,
                      child: Text(
                        AppStrings.t('update_later'),
                        style: TextStyle(
                          color: AppColors.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  FilledButton(
                    onPressed: _busy ? null : _handleUpdate,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: AppColors.onPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: _busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.onPrimary,
                            ),
                          )
                        : Text(
                            AppStrings.t('update_action'),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
