import 'package:flutter/material.dart';

import 'package:kantin_cerdas/shared/widgets/kc_credential_actions.dart';
import 'package:kantin_cerdas/shared/widgets/kc_password_reset_action.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

class KcAccountPreferences extends StatelessWidget {
  const KcAccountPreferences({
    super.key,
    required this.themeMode,
    required this.onThemeModeChanged,
    required this.canManageCredentials,
    required this.isLoggingOut,
    this.onChangeEmail,
    this.onChangePassword,
    this.onRequestPasswordReset,
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final bool canManageCredentials;
  final bool isLoggingOut;
  final KcChangeCredential? onChangeEmail;
  final KcChangeCredential? onChangePassword;
  final VoidCallback? onRequestPasswordReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text('Tema Aplikasi', style: theme.textTheme.titleMedium),
        ),
        const SizedBox(height: KcSpacing.xs),
        RadioGroup<ThemeMode>(
          groupValue: themeMode,
          onChanged: (mode) {
            if (mode != null) onThemeModeChanged(mode);
          },
          child: const Column(
            children: [
              RadioListTile(
                contentPadding: EdgeInsets.zero,
                minTileHeight: KcSizes.minimumTouchTarget,
                value: ThemeMode.system,
                title: Text('Ikuti sistem'),
              ),
              Divider(),
              RadioListTile(
                contentPadding: EdgeInsets.zero,
                minTileHeight: KcSizes.minimumTouchTarget,
                value: ThemeMode.light,
                title: Text('Mode Terang'),
              ),
              Divider(),
              RadioListTile(
                contentPadding: EdgeInsets.zero,
                minTileHeight: KcSizes.minimumTouchTarget,
                value: ThemeMode.dark,
                title: Text('Mode Gelap'),
              ),
            ],
          ),
        ),
        const Divider(height: KcSpacing.lg),
        Semantics(
          header: true,
          child: Text('Keamanan Akun', style: theme.textTheme.titleMedium),
        ),
        const SizedBox(height: KcSpacing.xs),
        if (canManageCredentials) ...[
          KcCredentialActions(
            onChangeEmail: onChangeEmail,
            onChangePassword: onChangePassword,
            isDisabled: isLoggingOut,
          ),
          KcPasswordResetAction(
            isLoggingOut: isLoggingOut,
            onConfirmed: onRequestPasswordReset,
          ),
        ] else
          Text(
            'Akun ini terhubung dengan Google. Kelola password melalui akun Google kamu.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}
