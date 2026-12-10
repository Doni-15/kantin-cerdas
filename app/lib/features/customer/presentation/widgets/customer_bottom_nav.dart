import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// Empat destinasi root navigasi Customer (simetris di kiri & kanan FAB robot).
enum CustomerRootTab {
  home('Beranda', Icons.home_outlined, Icons.home_rounded),
  search('Cari', Icons.search_rounded, Icons.search_rounded),
  orders('Pesanan', Icons.receipt_long_outlined, Icons.receipt_long_rounded),
  profile('Profil', Icons.person_outline_rounded, Icons.person_rounded);

  const CustomerRootTab(this.label, this.icon, this.activeIcon);

  final String label;
  final IconData icon;
  final IconData activeIcon;
}

/// Shell root Customer dengan `BottomAppBar` + `CircularNotchedRectangle` dan
/// FAB robot `Icons.smart_toy_rounded` pada posisi `centerDocked` tanpa label visual.
///
/// Hanya digunakan pada layar root (Beranda, Cari, Pesanan, Profil),
/// bukan pada subhalaman detail.
class CustomerRootScaffold extends StatelessWidget {
  const CustomerRootScaffold({
    super.key,
    required this.currentTab,
    required this.onSelectTab,
    required this.onOpenAssistant,
    required this.body,
    this.appBar,
  });

  final CustomerRootTab currentTab;
  final ValueChanged<CustomerRootTab> onSelectTab;
  final VoidCallback onOpenAssistant;
  final Widget body;
  final PreferredSizeWidget? appBar;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final labelHeight = MediaQuery.textScalerOf(context).scale(16);
    final labelsBelowNotch =
        labelHeight > 20 && MediaQuery.sizeOf(context).width <= 440;
    // The center-docked button and its notch extend this far into the bar.
    const dockDepth = 34.0;

    return Scaffold(
      backgroundColor: colors.surface,
      appBar: appBar,
      body: body,
      floatingActionButtonLocation: FloatingActionButtonLocation.centerDocked,
      floatingActionButton: Semantics(
        button: true,
        label: 'Bow Wow',
        child: FloatingActionButton(
          onPressed: onOpenAssistant,
          tooltip: 'Bow Wow',
          shape: const CircleBorder(),
          elevation: 0,
          focusElevation: 0,
          hoverElevation: 0,
          highlightElevation: 0,
          backgroundColor: colors.primary,
          foregroundColor: colors.onPrimary,
          child: const Icon(Icons.smart_toy_rounded, semanticLabel: 'Bow Wow'),
        ),
      ),
      bottomNavigationBar: BottomAppBar(
        color: colors.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: const CircularNotchedRectangle(),
        notchMargin: 6,
        padding: labelsBelowNotch
            ? EdgeInsets.zero
            : const EdgeInsets.symmetric(horizontal: KcSpacing.xs),
        height: labelsBelowNotch
            ? labelHeight + 24 + dockDepth
            : math.max(64, labelHeight * 2 + 24),
        child: Padding(
          padding: EdgeInsets.only(top: labelsBelowNotch ? dockDepth : 0),
          child: Row(
            children: [
              for (final tab in CustomerRootTab.values) ...[
                if (!labelsBelowNotch && tab == CustomerRootTab.orders)
                  const SizedBox(width: 64),
                Expanded(
                  flex: labelsBelowNotch
                      ? switch (tab) {
                          CustomerRootTab.home || CustomerRootTab.orders => 62,
                          CustomerRootTab.search ||
                          CustomerRootTab.profile => 38,
                        }
                      : 1,
                  child: _NavTabButton(
                    tab: tab,
                    selected: currentTab == tab,
                    maxLabelLines: labelsBelowNotch ? 1 : 2,
                    onTap: () => onSelectTab(tab),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _NavTabButton extends StatelessWidget {
  const _NavTabButton({
    required this.tab,
    required this.selected,
    required this.maxLabelLines,
    required this.onTap,
  });

  final CustomerRootTab tab;
  final bool selected;
  final int maxLabelLines;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final fg = selected ? colors.primary : colors.onSurfaceVariant;
    final lineHeight = MediaQuery.textScalerOf(context).scale(16);

    return Semantics(
      button: true,
      selected: selected,
      label: tab.label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(KcRadius.control),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: KcSizes.minimumTouchTarget,
            minHeight: KcSizes.minimumTouchTarget,
          ),
          child: Tooltip(
            message: tab.label,
            excludeFromSemantics: true,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(selected ? tab.activeIcon : tab.icon, color: fg, size: 22),
                const SizedBox(height: 2),
                SizedBox(
                  height: lineHeight > 16
                      ? lineHeight * maxLabelLines
                      : lineHeight,
                  child: Text(
                    tab.label,
                    maxLines: maxLabelLines,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelMedium?.copyWith(
                      color: fg,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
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
