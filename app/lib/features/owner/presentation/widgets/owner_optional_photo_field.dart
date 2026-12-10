import 'package:flutter/material.dart';

import 'package:kantin_cerdas/features/owner/presentation/widgets/owner_presentation_helpers.dart';
import 'package:kantin_cerdas/shared/widgets/kc_confirm_sheet.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// Pratinjau dan kontrol foto opsional datar untuk formulir kantin dan menu
/// Owner (tanpa kotak kartu pembungkus ganda). Pemanggil menahan pilihan
/// sementara hingga penyimpanan berhasil atau dibatalkan.
class OwnerOptionalPhotoField extends StatelessWidget {
  const OwnerOptionalPhotoField({
    super.key,
    required this.subject,
    required this.fallbackIcon,
    this.photo,
    this.onPick,
    this.onDiscard,
    this.hasPendingPhoto = false,
    this.isPicking = false,
    this.isSaving = false,
    this.errorMessage,
  });

  final String subject;
  final IconData fallbackIcon;
  final ImageProvider<Object>? photo;
  final VoidCallback? onPick;
  final VoidCallback? onDiscard;
  final bool hasPendingPhoto;
  final bool isPicking;
  final bool isSaving;
  final String? errorMessage;

  static Future<bool> confirmSave(
    BuildContext context, {
    required String subject,
    required bool replacesExisting,
  }) async {
    return await KcConfirmSheet.show(
          context,
          title: replacesExisting
              ? 'Ganti foto $subject?'
              : 'Simpan foto $subject?',
          description: replacesExisting
              ? 'Foto yang kamu pilih akan menggantikan foto $subject saat ini.'
              : 'Foto yang kamu pilih akan disimpan bersama data $subject.',
          confirmLabel: 'Simpan',
          cancelLabel: 'Batal',
        ) ==
        true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final capitalizedSubject = subject[0].toUpperCase() + subject.substring(1);
    final disabled = isPicking || isSaving;
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;

    Widget fallback() => Icon(
      fallbackIcon,
      size: 28,
      color: colors.onSurfaceVariant,
      semanticLabel: 'Foto $subject belum tersedia',
    );

    Widget previewBox(double size) => ClipRRect(
      borderRadius: BorderRadius.circular(KcRadius.small),
      child: Container(
        width: size,
        height: size,
        color: colors.surfaceContainer,
        child: photo == null
            ? fallback()
            : Image(
                image: ResizeImage(
                  photo!,
                  width: 512,
                  height: 512,
                  policy: ResizeImagePolicy.fit,
                ),
                fit: BoxFit.cover,
                semanticLabel: hasPendingPhoto
                    ? 'Pratinjau foto $subject'
                    : 'Foto $subject',
                errorBuilder: (_, _, _) => fallback(),
              ),
      ),
    );

    if (onPick == null) {
      return Align(alignment: Alignment.centerLeft, child: previewBox(88));
    }

    final pickButton = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: KcSizes.minimumTouchTarget),
      child: OutlinedButton.icon(
        onPressed: disabled ? null : onPick,
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.onSurface,
          side: BorderSide(color: colors.outline),
          padding: const EdgeInsets.symmetric(
            horizontal: KcSpacing.sm,
            vertical: KcSpacing.xs,
          ),
        ),
        icon: Icon(Icons.camera_alt_outlined, size: 18, color: colors.primary),
        label: Text(
          isPicking
              ? 'Memilih Foto...'
              : 'Pilih Foto $capitalizedSubject (Opsional)',
          textAlign: TextAlign.center,
        ),
      ),
    );

    final Widget? pendingStatus = hasPendingPhoto
        ? Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Foto baru belum disimpan.',
              style: textTheme.bodySmall?.copyWith(color: colors.primary),
            ),
          )
        : null;

    final Widget? discardAction = hasPendingPhoto && onDiscard != null
        ? ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: KcSizes.minimumTouchTarget,
            ),
            child: TextButton(
              onPressed: disabled ? null : onDiscard,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: KcSpacing.xs,
                  vertical: KcSpacing.xs,
                ),
              ),
              child: const Text('Batalkan pilihan foto'),
            ),
          )
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final stackVertical =
                constraints.maxWidth < 250 || textScale > 1.35;

            if (stackVertical) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  previewBox(80),
                  const SizedBox(height: KcSpacing.sm),
                  SizedBox(width: double.infinity, child: pickButton),
                  ?pendingStatus,
                  ?discardAction,
                ],
              );
            }

            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                previewBox(72),
                const SizedBox(width: KcSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [pickButton, ?pendingStatus, ?discardAction],
                  ),
                ),
              ],
            );
          },
        ),
        if (errorMessage case final message?) ...[
          const SizedBox(height: KcSpacing.xs),
          Semantics(
            liveRegion: true,
            child: Text(
              message,
              style: textTheme.bodySmall?.copyWith(color: colors.error),
            ),
          ),
        ],
        const SizedBox(height: KcSpacing.md),
        const OwnerHairlineDivider(),
      ],
    );
  }
}
