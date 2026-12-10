import 'package:flutter/material.dart';

import 'package:kantin_cerdas/features/auth/presentation/pages/login_page.dart';
import 'package:kantin_cerdas/shared/widgets/kc_primary_button.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// Layar bootstrap untuk pemuatan awal serta pemulihan setelah gagal.
class AppLoadingScreen extends StatelessWidget {
  const AppLoadingScreen({
    super.key,
    this.statusMessage = 'Memeriksa sesi akun...',
    this.errorMessage,
    this.onRetry,
    this.onFallbackToLogin,
  });

  final String statusMessage;
  final String? errorMessage;
  final VoidCallback? onRetry;
  final VoidCallback? onFallbackToLogin;

  bool get _isFailed => errorMessage != null && errorMessage!.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Scaffold(
      backgroundColor: colors.surface,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(
              horizontal: KcSpacing.lg,
              vertical: KcSpacing.lg,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Semantics(
                liveRegion: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Image.asset(
                      LoginPage.appLogoAssetPath,
                      height: 72,
                      fit: BoxFit.contain,
                      excludeFromSemantics: true,
                    ),
                    const SizedBox(height: KcSpacing.sm),
                    Text(
                      'Kantin Cerdas',
                      style: textTheme.headlineLarge,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: KcSpacing.lg),
                    if (!_isFailed) ...[
                      const SizedBox.square(
                        dimension: 24,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      ),
                      const SizedBox(height: KcSpacing.sm),
                      Text(
                        statusMessage,
                        textAlign: TextAlign.center,
                        style: textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ] else ...[
                      Icon(
                        Icons.cloud_off_outlined,
                        size: 36,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(height: KcSpacing.sm),
                      Text(
                        'Gagal menyiapkan aplikasi',
                        textAlign: TextAlign.center,
                        style: textTheme.titleMedium?.copyWith(
                          color: colors.onSurface,
                        ),
                      ),
                      const SizedBox(height: KcSpacing.xs),
                      Text(
                        errorMessage!.trim(),
                        textAlign: TextAlign.center,
                        style: textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: KcSpacing.lg),
                      if (onRetry != null)
                        KcPrimaryButton(label: 'Coba Lagi', onPressed: onRetry),
                      if (onFallbackToLogin != null) ...[
                        const SizedBox(height: KcSpacing.xs),
                        ConstrainedBox(
                          constraints: const BoxConstraints(
                            minWidth: KcSizes.minimumTouchTarget,
                            minHeight: KcSizes.minimumTouchTarget,
                          ),
                          child: TextButton(
                            onPressed: onFallbackToLogin,
                            child: const Text('Kembali ke Login'),
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
