import 'package:kantin_cerdas/shared/widgets/kc_account_rows.dart';
import 'package:flutter/material.dart';

import 'package:kantin_cerdas/features/auth/application/auth_state.dart';
import 'package:kantin_cerdas/features/owner/presentation/widgets/owner_presentation_helpers.dart';
import 'package:kantin_cerdas/shared/widgets/kc_confirm_sheet.dart';
import 'package:kantin_cerdas/shared/widgets/kc_logout_guard.dart';
import 'package:kantin_cerdas/shared/widgets/kc_primary_button.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// UI-OWNER-008 — Akun Owner & Beralih ke Mode Customer.
///
/// Pola profil & pengaturan mobile datar tanpa tumpukan kartu pembungkus:
/// identitas akun, baris navigasi `Informasi Akun` & `Pengaturan`, tombol
/// `Beralih ke Customer`, serta aksi `Keluar` dengan konfirmasi.
class OwnerAccountPage extends StatelessWidget {
  const OwnerAccountPage({
    super.key,
    required this.account,
    required this.onSwitchToCustomer,
    required this.onLogout,
    this.isLoggingOut = false,
    this.onOpenAccountInfo,
    this.onOpenSettings,
    this.photoProvider,
  });

  final AuthAccountDto account;
  final VoidCallback onSwitchToCustomer;
  final VoidCallback onLogout;
  final bool isLoggingOut;
  final VoidCallback? onOpenAccountInfo;
  final VoidCallback? onOpenSettings;

  final ImageProvider<Object>? photoProvider;

  Future<void> _confirmLogout(BuildContext context) async {
    final confirmed = await KcConfirmSheet.show(
      context,
      title: 'Keluar dari akun?',
      description:
          'Kamu perlu masuk kembali dengan email atau akun Google untuk mengakses kantinmu.',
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
    final textTheme = theme.textTheme;

    final displayName = (account.displayName ?? account.suggestedName ?? '')
        .trim();
    final shownName = displayName.isEmpty ? 'Pemilik Kantin' : displayName;

    return KcLogoutGuard(
      isLoggingOut: isLoggingOut,
      child: Scaffold(
        backgroundColor: colors.surface,
        appBar: AppBar(title: const Text('Akun Owner')),
        body: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: KcSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Identitas profil langsung di permukaan halaman (tanpa kartu).
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    KcSpacing.pageHorizontal,
                    KcSpacing.xs,
                    KcSpacing.pageHorizontal,
                    KcSpacing.md,
                  ),
                  child: KcAccountIdentity(
                    name: shownName,
                    email: account.email,
                    role: 'Pemilik Kantin',
                    photo: photoProvider,
                  ),
                ),

                const OwnerHairlineDivider(),

                // Baris pengaturan native datar.
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: KcSpacing.pageHorizontal,
                  ),
                  child: KcAccountActionRow(
                    icon: Icons.person_outline_rounded,
                    label: 'Informasi Akun',
                    onTap: onOpenAccountInfo,
                  ),
                ),
                const OwnerHairlineDivider(indent: 52),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: KcSpacing.pageHorizontal,
                  ),
                  child: KcAccountActionRow(
                    icon: Icons.settings_outlined,
                    label: 'Pengaturan',
                    onTap: onOpenSettings,
                  ),
                ),

                const OwnerHairlineDivider(),

                // Beralih ke mode Customer tanpa kotak pembungkus.
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    KcSpacing.pageHorizontal,
                    KcSpacing.md,
                    KcSpacing.pageHorizontal,
                    KcSpacing.md,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Mode Aplikasi',
                        style: textTheme.labelLarge?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Pesan makanan di kantin lain tanpa keluar dari akun.',
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: KcSpacing.sm),
                      KcPrimaryButton(
                        label: 'Beralih ke Customer',
                        onPressed: onSwitchToCustomer,
                      ),
                    ],
                  ),
                ),

                const OwnerHairlineDivider(),

                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: KcSpacing.pageHorizontal,
                  ),
                  child: KcAccountActionRow(
                    icon: Icons.logout_rounded,
                    label: isLoggingOut ? 'Keluar...' : 'Keluar',
                    isDestructive: true,
                    isBusy: isLoggingOut,
                    onTap: () => _confirmLogout(context),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
