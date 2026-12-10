import 'package:kantin_cerdas/shared/widgets/kc_account_rows.dart';
import 'package:kantin_cerdas/shared/widgets/kc_account_preferences.dart';
import 'package:kantin_cerdas/shared/widgets/kc_credential_actions.dart';
import 'package:kantin_cerdas/shared/widgets/kc_logout_guard.dart';
import 'package:flutter/material.dart';

import 'package:kantin_cerdas/features/auth/application/auth_state.dart';
import 'package:kantin_cerdas/shared/widgets/kc_confirm_sheet.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// UI-ADMIN-005 — Akun Admin dan Pengaturan.
///
/// Menampilkan identitas Admin, pilihan tema (`Ikuti sistem` / `Mode Terang` /
/// `Mode Gelap`), informasi keamanan login sesuai metode Auth aktual, info
/// Tentang Aplikasi, serta logout wajib melalui `KcConfirmSheet`.
/// Tanpa tombol ubah role Admin.
class AdminAccountPage extends StatelessWidget {
  const AdminAccountPage({
    super.key,
    required this.account,
    required this.themeMode,
    required this.onThemeModeChanged,
    required this.onLogout,
    this.isLoggingOut = false,
    this.onRequestPasswordReset,
    this.onChangeEmail,
    this.onChangePassword,
    this.appVersionLabel,
    this.photoProvider,
  });

  final AuthAccountDto account;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final VoidCallback onLogout;
  final bool isLoggingOut;
  final VoidCallback? onRequestPasswordReset;
  final KcChangeCredential? onChangeEmail;
  final KcChangeCredential? onChangePassword;
  final String? appVersionLabel;

  final ImageProvider<Object>? photoProvider;

  Future<void> _confirmLogout(BuildContext context) async {
    final confirmed = await KcConfirmSheet.show(
      context,
      title: 'Keluar dari akun Admin?',
      description:
          'Sesi di perangkat ini akan diakhiri dan kamu perlu masuk kembali untuk mengakses panel Admin.',
      confirmLabel: 'Keluar',
      cancelLabel: 'Batal',
      isDestructive: true,
    );
    if (confirmed == true && context.mounted && !isLoggingOut) {
      onLogout();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final rawName = (account.displayName ?? account.suggestedName ?? '').trim();
    final shownName = rawName.isEmpty ? 'Admin' : rawName;

    return KcLogoutGuard(
      isLoggingOut: isLoggingOut,
      child: Scaffold(
        backgroundColor: colors.surface,
        appBar: AppBar(title: const Text('Akun Admin')),
        body: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(KcSpacing.pageHorizontal),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                KcAccountIdentity(
                  name: shownName,
                  email: account.email,
                  role: 'Admin',
                  photo: photoProvider,
                ),
                const Divider(height: KcSpacing.lg),
                KcAccountPreferences(
                  themeMode: themeMode,
                  onThemeModeChanged: onThemeModeChanged,
                  canManageCredentials: account.canManageCredentials,
                  isLoggingOut: isLoggingOut,
                  onChangeEmail: onChangeEmail,
                  onChangePassword: onChangePassword,
                  onRequestPasswordReset: onRequestPasswordReset,
                ),
                const Divider(height: KcSpacing.lg),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.info_outline_rounded),
                  title: const Text('Tentang Aplikasi'),
                  subtitle: Text(
                    appVersionLabel != null &&
                            appVersionLabel!.trim().isNotEmpty
                        ? 'Kantin Cerdas · ${appVersionLabel!.trim()}'
                        : 'Kantin Cerdas',
                  ),
                ),
                const Divider(),
                KcAccountActionRow(
                  icon: Icons.logout_rounded,
                  label: isLoggingOut ? 'Keluar...' : 'Keluar',
                  isDestructive: true,
                  isBusy: isLoggingOut,
                  onTap: () => _confirmLogout(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
