import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:kantin_cerdas/core/network/kc_api_exception.dart';
import 'package:kantin_cerdas/core/network/kc_http_client.dart';
import 'package:kantin_cerdas/features/ai/data/models/ai_chat_message.dart';
import 'package:kantin_cerdas/features/ai/data/models/ai_models.dart';

/// Halaman pesan percakapan dari server (`GET /v1/ai/conversations/:id/messages`).
class AiConversationMessagesPageDto {
  const AiConversationMessagesPageDto({
    required this.conversation,
    required this.messages,
    this.hasMore = false,
    this.nextCursor,
  });

  final AiConversationSummaryDto conversation;
  final List<AiChatMessage> messages;
  final bool hasMore;
  final AiMessageCursorDto? nextCursor;
}

/// Kontrak repository Bow Wow AI Assistant sesuai endpoint `/v1/ai/*` (v2).
/// Bersifat read-only terhadap katalog — TIDAK ada endpoint keranjang/checkout (`AI-005`).
abstract interface class AiRepository {
  Future<AiStatusSnapshotDto> getStatus({required String bearerToken});

  Future<AiChatResultDto> chat({
    required String bearerToken,
    required String message,
    required String idempotencyKey,
    String? conversationId,
  });

  Future<AiConversationListPageDto> listConversations({
    required String bearerToken,
    String? query,
    int limit = 20,
    String? beforeUpdatedAt,
    String? beforeId,
  });

  Future<AiConversationMessagesPageDto> getConversationMessagesPage({
    required String bearerToken,
    required String conversationId,
    int limit = 40,
    int? beforeTurnIndex,
    String? beforeRole,
    String? beforeId,
  });

  Future<List<AiChatMessage>> getConversationMessages({
    required String bearerToken,
    required String conversationId,
    int limit = 40,
  });

  Future<AiConversationSummaryDto> renameConversation({
    required String bearerToken,
    required String conversationId,
    required String title,
  });

  Future<AiDeleteHistoryResultDto> deleteConversationHistory({
    required String bearerToken,
    required String conversationId,
  });
}

class HttpAiRepository implements AiRepository {
  const HttpAiRepository(this._client);

  /// 35s client timeout > 30s Shelf request timeout > 25s Bow Wow turn deadline (FINAL-002).
  static const Duration chatTimeout = Duration(seconds: 35);

  final KcHttpClient _client;

  @override
  Future<AiStatusSnapshotDto> getStatus({required String bearerToken}) async {
    return AiStatusSnapshotDto.fromJson(
      _requireMap(
        await _client.getJson(
          '/ai/status',
          bearerToken: bearerToken,
          deduplicate: true,
        ),
      ),
    );
  }

  @override
  Future<AiChatResultDto> chat({
    required String bearerToken,
    required String message,
    required String idempotencyKey,
    String? conversationId,
  }) async {
    final cleanConv = conversationId?.trim();
    return AiChatResultDto.fromJson(
      _requireMap(
        await _client.postJson(
          '/ai/chat',
          bearerToken: bearerToken,
          idempotencyKey: idempotencyKey,
          timeoutOverride: chatTimeout,
          body: <String, Object?>{
            'message': message.trim(),
            if (cleanConv != null && cleanConv.isNotEmpty)
              'conversation_id': cleanConv,
          },
        ),
      ),
    );
  }

  @override
  Future<AiConversationListPageDto> listConversations({
    required String bearerToken,
    String? query,
    int limit = 20,
    String? beforeUpdatedAt,
    String? beforeId,
  }) async {
    final cleanQuery = query?.trim();
    final qp = <String, String>{
      'limit': '$limit',
      if (cleanQuery != null && cleanQuery.isNotEmpty) 'q': cleanQuery,
      if (beforeUpdatedAt != null &&
          beforeUpdatedAt.trim().isNotEmpty &&
          beforeId != null &&
          beforeId.trim().isNotEmpty) ...{
        'before_updated_at': beforeUpdatedAt.trim(),
        'before_id': beforeId.trim(),
      },
    };
    return AiConversationListPageDto.fromJson(
      _requireMap(
        await _client.getJson(
          '/ai/conversations',
          bearerToken: bearerToken,
          queryParameters: qp,
          deduplicate: true,
        ),
      ),
    );
  }

  @override
  Future<AiConversationMessagesPageDto> getConversationMessagesPage({
    required String bearerToken,
    required String conversationId,
    int limit = 40,
    int? beforeTurnIndex,
    String? beforeRole,
    String? beforeId,
  }) async {
    final qp = <String, String>{
      'limit': '$limit',
      if (beforeTurnIndex != null) 'before_turn_index': '$beforeTurnIndex',
      if (beforeTurnIndex != null &&
          beforeRole != null &&
          beforeRole.trim().isNotEmpty &&
          beforeId != null &&
          beforeId.trim().isNotEmpty) ...{
        'before_role': beforeRole.trim(),
        'before_id': beforeId.trim(),
      },
    };
    final map = _requireMap(
      await _client.getJson(
        '/ai/conversations/$conversationId/messages',
        bearerToken: bearerToken,
        queryParameters: qp,
        deduplicate: true,
      ),
    );
    final rawConv = map['conversation'];
    final conversation = rawConv is Map
        ? AiConversationSummaryDto.fromJson(Map<String, Object?>.from(rawConv))
        : AiConversationSummaryDto(
            id: conversationId,
            turnCount: 0,
            createdAt: '',
            updatedAt: '',
          );
    final rawMessages = map['messages'];
    final out = <AiChatMessage>[];
    if (rawMessages is List) {
      for (final entry in rawMessages) {
        if (entry is Map) {
          final parsed = AiChatMessage.tryFromServerJson(
            Map<String, Object?>.from(entry),
          );
          if (parsed != null) out.add(parsed);
        }
      }
    }
    return AiConversationMessagesPageDto(
      conversation: conversation,
      messages: out,
      hasMore: map['has_more'] == true,
      nextCursor: AiMessageCursorDto.tryFromJson(map['next_cursor']),
    );
  }

  @override
  Future<List<AiChatMessage>> getConversationMessages({
    required String bearerToken,
    required String conversationId,
    int limit = 40,
  }) async => (await getConversationMessagesPage(
    bearerToken: bearerToken,
    conversationId: conversationId,
    limit: limit,
  )).messages;

  @override
  Future<AiConversationSummaryDto> renameConversation({
    required String bearerToken,
    required String conversationId,
    required String title,
  }) async {
    final map = _requireMap(
      await _client.patchJson(
        '/ai/conversations/$conversationId',
        bearerToken: bearerToken,
        body: <String, Object?>{'title': title.trim()},
      ),
    );
    final rawConv = map['conversation'];
    if (rawConv is! Map) throw KcApiException.invalidResponse();
    return AiConversationSummaryDto.fromJson(
      Map<String, Object?>.from(rawConv),
    );
  }

  @override
  Future<AiDeleteHistoryResultDto> deleteConversationHistory({
    required String bearerToken,
    required String conversationId,
  }) async {
    return AiDeleteHistoryResultDto.fromJson(
      _requireMap(
        await _client.deleteJson(
          '/ai/conversations/$conversationId',
          bearerToken: bearerToken,
        ),
      ),
    );
  }

  Map<String, Object?> _requireMap(Object? data) {
    if (data is Map) return Map<String, Object?>.from(data);
    throw KcApiException.invalidResponse();
  }
}

final aiRepositoryProvider = Provider<AiRepository>(
  (ref) => HttpAiRepository(ref.watch(kcHttpClientProvider)),
);
