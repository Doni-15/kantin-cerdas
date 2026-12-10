import 'package:flutter/material.dart';

import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

class KcAccountIdentity extends StatelessWidget {
  const KcAccountIdentity({
    super.key,
    required this.name,
    required this.email,
    required this.role,
    this.photo,
    this.selectableEmail = false,
  });

  final String name;
  final String email;
  final String role;
  final ImageProvider<Object>? photo;
  final bool selectableEmail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final supporting = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Row(
      children: [
        CircleAvatar(
          radius: 28,
          backgroundColor: theme.colorScheme.surfaceContainer,
          foregroundImage: photo,
          onForegroundImageError: photo == null ? null : (_, _) {},
          child: const Icon(Icons.person_outline_rounded),
        ),
        const SizedBox(width: KcSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: theme.textTheme.titleLarge),
              const SizedBox(height: KcSpacing.xs / 2),
              if (selectableEmail)
                SelectionArea(child: Text(email, style: supporting))
              else
                Text(email, style: supporting),
              const SizedBox(height: KcSpacing.xs / 2),
              Text(role, style: supporting),
            ],
          ),
        ),
      ],
    );
  }
}

class KcAccountActionRow extends StatelessWidget {
  const KcAccountActionRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.description,
    this.isDestructive = false,
    this.isBusy = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final String? description;
  final bool isDestructive;
  final bool isBusy;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      minLeadingWidth: 24,
      horizontalTitleGap: KcSpacing.sm,
      minTileHeight: KcSizes.minimumTouchTarget,
      textColor: isDestructive ? colors.error : null,
      iconColor: isDestructive ? colors.error : colors.onSurfaceVariant,
      enabled: !isBusy && onTap != null,
      leading: isBusy
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(icon),
      title: Semantics(
        label: isDestructive && !isBusy ? 'Keluar dari akun' : null,
        excludeSemantics: isDestructive && !isBusy,
        child: Text(label),
      ),
      subtitle: description == null ? null : Text(description!),
      trailing: isDestructive ? null : const Icon(Icons.chevron_right_rounded),
      onTap: isBusy ? null : onTap,
    );
  }
}
