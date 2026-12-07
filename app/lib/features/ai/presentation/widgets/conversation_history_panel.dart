import 'dart:async';

import 'package:flutter/material.dart';

import 'package:kantin_cerdas/features/ai/application/ai_conversation_grouping.dart';
import 'package:kantin_cerdas/features/ai/application/ai_state.dart';
import 'package:kantin_cerdas/shared/widgets/kc_confirm_sheet.dart';
import 'package:kantin_cerdas/shared/widgets/kc_empty_state.dart';
import 'package:kantin_cerdas/shared/widgets/kc_loading_state.dart';
import 'package:kantin_cerdas/shared/widgets/kc_search_field.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// Panel riwayat percakapan Bow Wow (digunakan di mobile left `Drawer` dan
/// persistent left Sidebar pada layar lebar `>= 840dp`).
class ConversationHistoryPanel extends StatefulWidget {
  const ConversationHistoryPanel({
    super.key,
    required this.aiState,
    required this.onNewChat,
    required this.onSelectConversation,
    required this.onRenameConversation,
    required this.onDeleteConversation,
    required this.onSearchConversations,
    required this.onLoadMoreConversations,
    required this.onRefreshConversations,
    this.onClose,
    this.clock,
  });

  final AiAssistantState aiState;
  final VoidCallback onNewChat;
  final ValueChanged<String> onSelectConversation;
  final Future<String?> Function(String conversationId, String newTitle)
  onRenameConversation;
  final Future<bool> Function(String conversationId) onDeleteConversation;
  final ValueChanged<String> onSearchConversations;
  final VoidCallback onLoadMoreConversations;
  final VoidCallback onRefreshConversations;
  final VoidCallback? onClose;
  final DateTime Function()? clock;

  @override
  State<ConversationHistoryPanel> createState() =>
      _ConversationHistoryPanelState();
}

class _ConversationHistoryPanelState extends State<ConversationHistoryPanel> {
  late final TextEditingController _searchController;
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(text: widget.aiState.searchQuery);
  }

  @override
  void didUpdateWidget(covariant ConversationHistoryPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.aiState.searchQuery != widget.aiState.searchQuery &&
        _searchController.text != widget.aiState.searchQuery &&
        widget.aiState.searchQuery.isEmpty) {
      _searchController.clear();
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      widget.onSearchConversations(value);
    });
  }

  void _onSearchSubmitted(String value) {
    _searchDebounce?.cancel();
    widget.onSearchConversations(value);
  }

  void _resetSearch() {
    _searchDebounce?.cancel();
    _searchController.clear();
    widget.onSearchConversations('');
  }

  Future<void> _openRenameDialog(AiConversationSummaryDto conv) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => RenameConversationDialog(
        initialTitle: conv.title ?? '',
        onSubmit: (nextTitle) =>
            widget.onRenameConversation(conv.id, nextTitle),
      ),
    );
  }

  Future<void> _confirmDelete(AiConversationSummaryDto conv) async {
    final confirmed = await KcConfirmSheet.show(
      context,
      title: 'Hapus percakapan?',
      description:
          'Percakapan "${conv.displayTitle}" akan dihapus permanen dari server dan perangkat ini. Percakapan lain tetap tersimpan dan kuota token harian tidak berubah.',
      confirmLabel: 'Hapus',
      cancelLabel: 'Batal',
      isDestructive: true,
    );
    if (confirmed == true && mounted) {
      await widget.onDeleteConversation(conv.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final state = widget.aiState;
    final now = (widget.clock ?? DateTime.now)();
    final groups = groupConversationsByJakartaDate(state.conversations, now);

    return Material(
      color: colors.surface,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header dengan identitas Bow Wow
            Padding(
              padding: const EdgeInsets.fromLTRB(
                KcSpacing.md,
                KcSpacing.sm,
                KcSpacing.xs,
                KcSpacing.xs,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.smart_toy_rounded,
                    color: colors.primary,
                    size: 24,
                  ),
                  const SizedBox(width: KcSpacing.xs),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Bow Wow',
                          style: textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          'Riwayat Percakapan',
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (widget.onClose != null)
                    IconButton(
                      onPressed: widget.onClose,
                      tooltip: 'Tutup riwayat',
                      constraints: const BoxConstraints(
                        minWidth: KcSizes.minimumTouchTarget,
                        minHeight: KcSizes.minimumTouchTarget,
                      ),
                      icon: const Icon(
                        Icons.close_rounded,
                        semanticLabel: 'Tutup riwayat',
                      ),
                    ),
                ],
              ),
            ),

            // Tombol New Chat
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: KcSpacing.md,
                vertical: KcSpacing.xs,
              ),
              child: FilledButton.tonalIcon(
                onPressed: widget.onNewChat,
                icon: const Icon(Icons.add_comment_outlined, size: 20),
                label: const Text('Percakapan Baru'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(
                    double.infinity,
                    KcSizes.minimumTouchTarget,
                  ),
                  alignment: Alignment.centerLeft,
                ),
              ),
            ),

            // Field pencarian judul percakapan
            Padding(
              padding: const EdgeInsets.fromLTRB(
                KcSpacing.md,
                0,
                KcSpacing.md,
                KcSpacing.sm,
              ),
              child: KcSearchField(
                controller: _searchController,
                hintText: 'Cari percakapan...',
                onChanged: _onSearchChanged,
                onSubmitted: _onSearchSubmitted,
                onCleared: () {
                  _searchDebounce?.cancel();
                  widget.onSearchConversations('');
                },
              ),
            ),

            const Divider(height: 1),

            // Daftar percakapan / state loading / empty / error
            Expanded(
              child: _buildListBody(
                context: context,
                state: state,
                groups: groups,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildListBody({
    required BuildContext context,
    required AiAssistantState state,
    required List<AiConversationGroupSection> groups,
  }) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    if (state.isLoadingConversations && state.conversations.isEmpty) {
      return const KcLoadingState(message: 'Memuat riwayat percakapan...');
    }

    if (state.conversationsErrorMessage != null &&
        state.conversations.isEmpty) {
      return KcEmptyState(
        icon: Icons.error_outline_rounded,
        title: 'Gagal memuat riwayat',
        description: state.conversationsErrorMessage,
        actionLabel: 'Coba lagi',
        onAction: widget.onRefreshConversations,
      );
    }

    if (groups.isEmpty) {
      if (state.searchQuery.isNotEmpty) {
        return KcEmptyState(
          icon: Icons.search_off_rounded,
          title: 'Percakapan tidak ditemukan',
          description:
              'Tidak ada percakapan dengan judul yang cocok dengan "${state.searchQuery}".',
          actionLabel: 'Reset pencarian',
          onAction: _resetSearch,
        );
      }
      return const KcEmptyState(
        icon: Icons.chat_bubble_outline_rounded,
        title: 'Belum ada percakapan',
        description:
            'Mulai tanya Bow Wow tentang menu, harga, atau kantin yang sedang buka.',
      );
    }

    return ListView(
      padding: const EdgeInsets.symmetric(
        horizontal: KcSpacing.xs,
        vertical: KcSpacing.xs,
      ),
      children: [
        if (state.conversationsErrorMessage != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              KcSpacing.xs,
              0,
              KcSpacing.xs,
              KcSpacing.xs,
            ),
            child: Container(
              padding: const EdgeInsets.all(KcSpacing.xs),
              decoration: BoxDecoration(
                color: colors.errorContainer,
                borderRadius: BorderRadius.circular(KcRadius.small),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      state.conversationsErrorMessage!,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onErrorContainer,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: widget.onRefreshConversations,
                    child: const Text('Coba lagi'),
                  ),
                ],
              ),
            ),
          ),
        for (final section in groups) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(
              KcSpacing.sm,
              KcSpacing.sm,
              KcSpacing.sm,
              4,
            ),
            child: Text(
              section.group.label,
              style: textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          for (final conv in section.conversations)
            _ConversationItemTile(
              key: ValueKey('conv-item-${conv.id}'),
              conversation: conv,
              isActive: state.conversationId == conv.id,
              isInFlight: state.inFlightConversationIds.contains(conv.id),
              isMutating: state.mutatingConversationIds.contains(conv.id),
              onTap: () => widget.onSelectConversation(conv.id),
              onRename: () => _openRenameDialog(conv),
              onDelete: () => _confirmDelete(conv),
            ),
        ],
        if (state.hasMoreConversations)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: KcSpacing.xs,
              vertical: KcSpacing.sm,
            ),
            child: state.isLoadingMoreConversations
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(KcSpacing.xs),
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                : OutlinedButton(
                    onPressed: widget.onLoadMoreConversations,
                    child: const Text('Muat lebih banyak'),
                  ),
          ),
      ],
    );
  }
}

enum _ConversationAction { rename, delete }

class _ConversationItemTile extends StatelessWidget {
  const _ConversationItemTile({
    super.key,
    required this.conversation,
    required this.isActive,
    required this.isInFlight,
    required this.isMutating,
    required this.onTap,
    required this.onRename,
    required this.onDelete,
  });

  final AiConversationSummaryDto conversation;
  final bool isActive;
  final bool isInFlight;
  final bool isMutating;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Semantics(
      selected: isActive,
      button: true,
      label: conversation.displayTitle,
      child: Material(
        color: isActive ? colors.secondaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(KcRadius.control),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(KcRadius.control),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: KcSizes.minimumTouchTarget,
            ),
            child: Padding(
              padding: const EdgeInsets.only(left: KcSpacing.sm, right: 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      conversation.displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium?.copyWith(
                        color: isActive
                            ? colors.onSecondaryContainer
                            : colors.onSurface,
                        fontWeight: isActive
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                  if (isInFlight)
                    const Padding(
                      padding: EdgeInsets.only(left: 6),
                      child: SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  PopupMenuButton<_ConversationAction>(
                    enabled: !isMutating,
                    tooltip: 'Opsi percakapan',
                    icon: Icon(
                      Icons.more_vert_rounded,
                      size: 20,
                      color: isActive
                          ? colors.onSecondaryContainer
                          : colors.onSurfaceVariant,
                    ),
                    onSelected: (action) {
                      switch (action) {
                        case _ConversationAction.rename:
                          onRename();
                        case _ConversationAction.delete:
                          onDelete();
                      }
                    },
                    itemBuilder: (context) => [
                      const PopupMenuItem<_ConversationAction>(
                        value: _ConversationAction.rename,
                        child: Row(
                          children: [
                            Icon(
                              Icons.drive_file_rename_outline_rounded,
                              size: 18,
                            ),
                            SizedBox(width: KcSpacing.xs),
                            Text('Ganti judul'),
                          ],
                        ),
                      ),
                      PopupMenuItem<_ConversationAction>(
                        value: _ConversationAction.delete,
                        child: Row(
                          children: [
                            Icon(
                              Icons.delete_outline_rounded,
                              size: 18,
                              color: colors.error,
                            ),
                            const SizedBox(width: KcSpacing.xs),
                            Text(
                              'Hapus',
                              style: TextStyle(color: colors.error),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Dialog penggantian judul percakapan dengan validasi Unicode 1..80 code points (Decision 3).
class RenameConversationDialog extends StatefulWidget {
  const RenameConversationDialog({
    super.key,
    required this.initialTitle,
    required this.onSubmit,
  });

  final String initialTitle;
  final Future<String?> Function(String newTitle) onSubmit;

  @override
  State<RenameConversationDialog> createState() =>
      _RenameConversationDialogState();
}

class _RenameConversationDialogState extends State<RenameConversationDialog> {
  late final TextEditingController _controller;
  bool _saving = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialTitle);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final raw = _controller.text;
    final validation = validateConversationTitle(raw);
    if (validation != null) {
      setState(() => _errorText = validation);
      return;
    }
    setState(() {
      _saving = true;
      _errorText = null;
    });
    final error = await widget.onSubmit(raw);
    if (!mounted) return;
    if (error != null) {
      setState(() {
        _saving = false;
        _errorText = error;
      });
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final codePoints = normalizeConversationTitle(_controller.text).runes.length;
    return AlertDialog(
      title: const Text('Ganti judul percakapan'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            enabled: !_saving,
            textInputAction: TextInputAction.done,
            onChanged: (_) {
              if (_errorText != null || true) {
                setState(() => _errorText = null);
              }
            },
            onSubmitted: (_) => unawaited(_submit()),
            decoration: InputDecoration(
              labelText: 'Judul percakapan',
              hintText: 'Contoh: Rekomendasi makan siang',
              errorText: _errorText,
              helperText: '$codePoints / $kcAiMaxConversationTitleLength karakter',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Simpan'),
        ),
      ],
    );
  }
}
