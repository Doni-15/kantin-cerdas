import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:kantin_cerdas/features/ai/application/ai_controller.dart';
import 'package:kantin_cerdas/features/ai/presentation/pages/food_assistant_page.dart';

MaterialPageRoute<void> foodAssistantRoute({
  required ValueChanged<String> onOpenMenuDetail,
  VoidCallback? onOpenCatalogSearch,
}) => MaterialPageRoute<void>(
  builder: (_) => Consumer(
    builder: (ctx, ref, _) {
      final aiState = ref.watch(aiAssistantControllerProvider);
      final aiCtrl = ref.read(aiAssistantControllerProvider.notifier);
      final clock = ref.read(aiStatusClockProvider);
      return FoodAssistantPage(
        aiState: aiState,
        onSendMessage: (text) => aiCtrl.sendMessage(text),
        onSendWithAdmission: (text, accepted) =>
            aiCtrl.sendMessage(text, onAccepted: accepted),
        onOpenMenuDetail: (rec) => onOpenMenuDetail(rec.id),
        onOpenCatalogSearch: onOpenCatalogSearch,
        onClearHistory: () => unawaited(aiCtrl.clearHistory()),
        onNewChat: aiCtrl.startNewChat,
        onSelectConversation: (id) => unawaited(aiCtrl.openConversation(id)),
        onRenameConversation: (id, title) =>
            aiCtrl.renameConversation(id, title),
        onDeleteConversation: (id) => aiCtrl.deleteConversation(id),
        onSearchConversations: (q) => unawaited(aiCtrl.searchConversations(q)),
        onLoadMoreConversations: () =>
            unawaited(aiCtrl.loadMoreConversations()),
        onRefreshConversations: () =>
            unawaited(aiCtrl.loadConversations(reset: true)),
        onLoadOlderMessages: () => aiCtrl.loadOlderMessages(),
        onRetryOpenConversation: () {
          final id = aiState.conversationId;
          if (id != null && id.isNotEmpty) {
            unawaited(aiCtrl.openConversation(id));
          } else {
            unawaited(aiCtrl.loadConversations(reset: true));
          }
        },
        clock: clock,
      );
    },
  ),
);
