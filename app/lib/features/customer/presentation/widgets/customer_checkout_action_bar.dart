import 'package:flutter/material.dart';

import 'package:kantin_cerdas/features/customer/presentation/widgets/customer_primary_button.dart';
import 'package:kantin_cerdas/shared/utils/kc_formatters.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// The total and order action stay visible while the Customer reviews items.
class CustomerCheckoutActionBar extends StatelessWidget {
  const CustomerCheckoutActionBar({
    super.key,
    required this.totalLabel,
    required this.totalAmount,
    required this.actionLabel,
    required this.loadingLabel,
    required this.onAction,
    required this.isLoading,
    required this.isDisabled,
    this.blockerMessage,
  });

  final String totalLabel;
  final int totalAmount;
  final String actionLabel;
  final String loadingLabel;
  final VoidCallback onAction;
  final bool isLoading;
  final bool isDisabled;
  final String? blockerMessage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final blocker = blockerMessage?.trim() ?? '';

    return Material(
      color: colors.surfaceContainerLow,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: colors.outlineVariant)),
        ),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(
            KcSpacing.pageHorizontal,
            KcSpacing.xs,
            KcSpacing.pageHorizontal,
            KcSpacing.xs,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (blocker.isNotEmpty) ...[
                Semantics(
                  liveRegion: true,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.errorContainer,
                      borderRadius: BorderRadius.circular(KcRadius.small),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(KcSpacing.xs),
                      child: Text(
                        blocker,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onErrorContainer,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: KcSpacing.xs),
              ],
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: KcSpacing.sm,
                runSpacing: KcSpacing.xs / 2,
                children: [
                  Text(
                    totalLabel,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    KcFormatters.idr(totalAmount),
                    style: theme.textTheme.titleMedium,
                  ),
                ],
              ),
              const SizedBox(height: KcSpacing.xs),
              CustomerPrimaryButton(
                label: actionLabel,
                loadingLabel: loadingLabel,
                isLoading: isLoading,
                onPressed: isDisabled || blocker.isNotEmpty ? null : onAction,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
