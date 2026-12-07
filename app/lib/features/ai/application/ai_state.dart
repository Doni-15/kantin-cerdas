import 'package:kantin_cerdas/features/ai/data/models/ai_chat_message.dart';
import 'package:kantin_cerdas/features/ai/data/models/ai_models.dart';

export 'package:kantin_cerdas/features/ai/data/models/ai_chat_message.dart';
export 'package:kantin_cerdas/features/ai/data/models/ai_models.dart';

const Object _sentinel = Object();

/// State modul Bow Wow AI Assistant (v2 Multi-Conversation).
///
/// - [verifiedQuota] bernilai `null` sampai backend mengirim kuota token
///   terverifikasi (TIDAK PERNAH mengarang kuota lokal).
/// - [isSending], [messages], [isLoadingMessages], [hasMoreOlderMessages], dan
///   [errorMessage] selalu mencerminkan percakapan/draft yang sedang aktif.
class AiAssistantState {
  const AiAssistantState({
    this.activeSlotKey = 'draft-1',
    this.conversationId,
    this.activeConversationTitle,
    this.messages = const [],
    this.verifiedQuota,
    this.statusSnapshot,
    this.isLoadingStatus = false,
    this.isSending = false,
    this.isLoadingMessages = false,
    this.isLoadingOlderMessages = false,
    this.hasMoreOlderMessages = false,
    this.isShowingOfflineCache = false,
    this.isUpgradeRequired = false,
    this.lastErrorRetryable = false,
    this.errorMessage,
    this.messagesErrorMessage,
    this.conversations = const [],
    this.isLoadingConversations = false,
    this.isLoadingMoreConversations = false,
    this.hasMoreConversations = false,
    this.totalConversationsCount = 0,
    this.searchQuery = '',
    this.conversationsErrorMessage,
    this.inFlightConversationIds = const {},
    this.mutatingConversationIds = const {},
  });

  final String activeSlotKey;
  final String? conversationId;
  final String? activeConversationTitle;
  final List<AiChatMessage> messages;
  final AiQuotaSnapshotDto? verifiedQuota;
  final AiStatusSnapshotDto? statusSnapshot;
  final bool isLoadingStatus;
  final bool isSending;
  final bool isLoadingMessages;
  final bool isLoadingOlderMessages;
  final bool hasMoreOlderMessages;
  final bool isShowingOfflineCache;
  final bool isUpgradeRequired;
  final bool lastErrorRetryable;
  final String? errorMessage;
  final String? messagesErrorMessage;

  // Multi-conversation history panel state
  final List<AiConversationSummaryDto> conversations;
  final bool isLoadingConversations;
  final bool isLoadingMoreConversations;
  final bool hasMoreConversations;
  final int totalConversationsCount;
  final String searchQuery;
  final String? conversationsErrorMessage;
  final Set<String> inFlightConversationIds;
  final Set<String> mutatingConversationIds;

  bool get isQuotaExhausted => verifiedQuota?.isExhausted ?? false;

  bool get isProviderUnavailable =>
      statusSnapshot != null && !statusSnapshot!.providerReady;

  bool get showUnavailableBanner =>
      isQuotaExhausted || isProviderUnavailable || isUpgradeRequired;

  bool get canSendMessage =>
      !isSending &&
      !isLoadingMessages &&
      !isQuotaExhausted &&
      !isProviderUnavailable &&
      !isUpgradeRequired;

  AiAssistantState copyWith({
    String? activeSlotKey,
    Object? conversationId = _sentinel,
    Object? activeConversationTitle = _sentinel,
    List<AiChatMessage>? messages,
    Object? verifiedQuota = _sentinel,
    Object? statusSnapshot = _sentinel,
    bool? isLoadingStatus,
    bool? isSending,
    bool? isLoadingMessages,
    bool? isLoadingOlderMessages,
    bool? hasMoreOlderMessages,
    bool? isShowingOfflineCache,
    bool? isUpgradeRequired,
    bool? lastErrorRetryable,
    Object? errorMessage = _sentinel,
    Object? messagesErrorMessage = _sentinel,
    List<AiConversationSummaryDto>? conversations,
    bool? isLoadingConversations,
    bool? isLoadingMoreConversations,
    bool? hasMoreConversations,
    int? totalConversationsCount,
    String? searchQuery,
    Object? conversationsErrorMessage = _sentinel,
    Set<String>? inFlightConversationIds,
    Set<String>? mutatingConversationIds,
  }) {
    return AiAssistantState(
      activeSlotKey: activeSlotKey ?? this.activeSlotKey,
      conversationId: identical(conversationId, _sentinel)
          ? this.conversationId
          : conversationId as String?,
      activeConversationTitle: identical(activeConversationTitle, _sentinel)
          ? this.activeConversationTitle
          : activeConversationTitle as String?,
      messages: messages ?? this.messages,
      verifiedQuota: identical(verifiedQuota, _sentinel)
          ? this.verifiedQuota
          : verifiedQuota as AiQuotaSnapshotDto?,
      statusSnapshot: identical(statusSnapshot, _sentinel)
          ? this.statusSnapshot
          : statusSnapshot as AiStatusSnapshotDto?,
      isLoadingStatus: isLoadingStatus ?? this.isLoadingStatus,
      isSending: isSending ?? this.isSending,
      isLoadingMessages: isLoadingMessages ?? this.isLoadingMessages,
      isLoadingOlderMessages:
          isLoadingOlderMessages ?? this.isLoadingOlderMessages,
      hasMoreOlderMessages: hasMoreOlderMessages ?? this.hasMoreOlderMessages,
      isShowingOfflineCache:
          isShowingOfflineCache ?? this.isShowingOfflineCache,
      isUpgradeRequired: isUpgradeRequired ?? this.isUpgradeRequired,
      lastErrorRetryable: lastErrorRetryable ?? this.lastErrorRetryable,
      errorMessage: identical(errorMessage, _sentinel)
          ? this.errorMessage
          : errorMessage as String?,
      messagesErrorMessage: identical(messagesErrorMessage, _sentinel)
          ? this.messagesErrorMessage
          : messagesErrorMessage as String?,
      conversations: conversations ?? this.conversations,
      isLoadingConversations:
          isLoadingConversations ?? this.isLoadingConversations,
      isLoadingMoreConversations:
          isLoadingMoreConversations ?? this.isLoadingMoreConversations,
      hasMoreConversations: hasMoreConversations ?? this.hasMoreConversations,
      totalConversationsCount:
          totalConversationsCount ?? this.totalConversationsCount,
      searchQuery: searchQuery ?? this.searchQuery,
      conversationsErrorMessage: identical(conversationsErrorMessage, _sentinel)
          ? this.conversationsErrorMessage
          : conversationsErrorMessage as String?,
      inFlightConversationIds:
          inFlightConversationIds ?? this.inFlightConversationIds,
      mutatingConversationIds:
          mutatingConversationIds ?? this.mutatingConversationIds,
    );
  }
}
