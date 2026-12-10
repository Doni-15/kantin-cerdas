import 'package:flutter/material.dart';

import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// Customer actions can grow vertically when their labels need more room.
class CustomerPrimaryButton extends StatelessWidget {
  const CustomerPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.loadingLabel,
    this.isLoading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final String? loadingLabel;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: isLoading ? null : onPressed,
      child: isLoading
          ? Semantics(
              liveRegion: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const SizedBox.square(
                    dimension: KcSpacing.md,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: KcSpacing.xs),
                  Flexible(
                    child: Text(
                      loadingLabel ?? label,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            )
          : Text(label, textAlign: TextAlign.center),
    );
  }
}
