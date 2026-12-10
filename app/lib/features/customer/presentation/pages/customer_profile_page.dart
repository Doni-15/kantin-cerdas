import 'package:kantin_cerdas/shared/widgets/kc_account_rows.dart';
import 'package:kantin_cerdas/shared/widgets/kc_logout_guard.dart';
import 'package:flutter/material.dart';

import 'package:kantin_cerdas/features/auth/application/auth_state.dart';
import 'package:kantin_cerdas/features/customer/application/customer_state.dart';
import 'package:kantin_cerdas/shared/widgets/kc_confirm_sheet.dart';
import 'package:kantin_cerdas/shared/widgets/kc_status_text.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// UI-CUSTOMER-009 — Profil Customer.
///
/// Profil ringkas (tanpa statistik belanja), pintu Edit Profil & Pengaturan,
/// kartu status Pengajuan Pemilik Kantin kontekstual, tombol "Masuk Area Owner"
/// bila role otoritatif backend adalah Owner, dan logout dengan konfirmasi.
class CustomerProfilePage extends StatelessWidget {
  const CustomerProfilePage({
    super.key,
    required this.account,
    required this.onOpenEditProfile,
    required this.onOpenSettings,
    required this.onOpenOwnerApplication,
    required this.onLogout,
    this.isLoggingOut = false,
    this.onEnterOwnerArea,
    this.applicationState,
    this.isLoadingApplication = false,
    this.photoProvider,
    this.applicationError,
    this.onRetryApplication,
  });

  final AuthAccountDto account;
  final VoidCallback onOpenEditProfile;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenOwnerApplication;
  final VoidCallback onLogout;
  final bool isLoggingOut;
  final VoidCallback? onEnterOwnerArea;
  final OwnerApplicationStateDto? applicationState;
  final bool isLoadingApplication;
  final ImageProvider<Object>? photoProvider;
  final String? applicationError;
  final VoidCallback? onRetryApplication;

  Future<void> _confirmLogout(BuildContext context) async {
    final confirmed = await KcConfirmSheet.show(
      context,
      title: 'Keluar dari akun?',
      description:
          'Kamu perlu masuk kembali untuk mengakses pesanan dan keranjang.',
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
    final roleLabel = switch (account.role) {
      KcAccountRole.customer => 'Customer',
      KcAccountRole.owner => 'Owner',
      KcAccountRole.admin => 'Admin',
    };

    return KcLogoutGuard(
      isLoggingOut: isLoggingOut,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            KcSpacing.pageHorizontal,
            KcSpacing.md,
            KcSpacing.pageHorizontal,
            KcSpacing.lg * 2,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Profil',
                style: textTheme.headlineLarge?.copyWith(
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(height: KcSpacing.md),

              KcAccountIdentity(
                name:
                    account.displayName ?? account.suggestedName ?? 'Pengguna',
                email: account.email,
                role: roleLabel,
                photo: photoProvider,
                selectableEmail: true,
              ),
              const Divider(height: KcSpacing.lg),

              KcAccountActionRow(
                icon: Icons.edit_outlined,
                label: 'Edit Profil',
                onTap: onOpenEditProfile,
              ),
              const Divider(),
              KcAccountActionRow(
                icon: Icons.settings_outlined,
                label: 'Pengaturan',
                onTap: onOpenSettings,
              ),
              const Divider(height: KcSpacing.lg),

              // Kelompok Pemilik Kantin (kontekstual dari role & backend)
              _buildOwnerSection(colors: colors, textTheme: textTheme),
              const SizedBox(height: KcSpacing.lg),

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
    );
  }

  Widget _buildOwnerSection({
    required ColorScheme colors,
    required TextTheme textTheme,
  }) {
    if (account.role == KcAccountRole.owner) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: KcSpacing.xs,
            runSpacing: KcSpacing.xs / 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Pemilik Kantin', style: textTheme.titleMedium),
              const KcStatusText(
                label: 'Disetujui',
                tone: KcStatusTone.success,
              ),
            ],
          ),
          const SizedBox(height: KcSpacing.xs),
          Text(
            'Kelola kantin dan pesanan.',
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: KcSpacing.sm),
          ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: KcSizes.minimumTouchTarget,
            ),
            child: FilledButton(
              onPressed: onEnterOwnerArea,
              child: const Text('Masuk Area Owner'),
            ),
          ),
        ],
      );
    }

    if (isLoadingApplication) {
      return Text(
        'Memuat status pengajuan pemilik kantin...',
        style: textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
      );
    }

    if (applicationError != null) {
      return Column(
        children: [
          Text(applicationError!),
          TextButton(
            onPressed: onRetryApplication,
            child: const Text('Coba lagi'),
          ),
        ],
      );
    }
    final latest = applicationState?.latestApplication;
    if (latest == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Punya kantin?', style: textTheme.titleMedium),
          const SizedBox(height: KcSpacing.xs),
          Text(
            'Buka dan kelola kantin di Kantin Cerdas.',
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: KcSpacing.sm),
          ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: KcSizes.minimumTouchTarget,
            ),
            child: OutlinedButton(
              onPressed: onOpenOwnerApplication,
              child: const Text('Ajukan Jadi Pemilik Kantin'),
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: KcSpacing.xs,
          runSpacing: KcSpacing.xs / 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Pengajuan Pemilik Kantin', style: textTheme.titleMedium),
            KcStatusText(label: latest.status.label, tone: latest.status.tone),
          ],
        ),
        const SizedBox(height: KcSpacing.xs),
        if (latest.status == OwnerApplicationStatus.rejected &&
            latest.rejectionReason != null &&
            latest.rejectionReason!.isNotEmpty)
          Text(
            'Alasan penolakan: ${latest.rejectionReason}',
            style: textTheme.bodySmall?.copyWith(color: colors.error),
          )
        else
          Text(
            latest.plannedStallName,
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        const SizedBox(height: KcSpacing.sm),
        ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: KcSizes.minimumTouchTarget,
          ),
          child: OutlinedButton(
            onPressed: onOpenOwnerApplication,
            child: Text(
              latest.status == OwnerApplicationStatus.rejected
                  ? 'Ajukan Kembali'
                  : 'Lihat Detail Pengajuan',
            ),
          ),
        ),
      ],
    );
  }
}
