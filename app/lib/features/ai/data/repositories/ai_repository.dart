import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:kantin_cerdas/core/network/kc_api_exception.dart';
import 'package:kantin_cerdas/core/network/kc_http_client.dart';
import 'package:kantin_cerdas/features/ai/data/models/ai_models.dart';
import 'package:kantin_cerdas/features/ai/data/models/ai_conversation_context_dto.dart';

/// Kontrak repository AI Food Assistant sesuai endpoint `/v1/ai/*`.
/// Bersifat read-only terhadap katalog — TIDAK ada endpoint keranjang/checkout (`AI-005`).
abstract interface class AiRepository {
  Future<AiStatusSnapshotDto> getStatus({required String bearerToken});

  Future<AiChatResultDto> chat({
    required String bearerToken,
    required String message,
    int? maxBudget,
    bool? includeUnavailable,
  });

  /// Pencarian rekomendasi katalog murni (konsumsi 0 kuota AI).
  Future<AiCatalogRecommendationsDto> recommendCatalog({
    required String bearerToken,
    String query = '',
    int? maxBudget,
    bool includeUnavailable = false,
  });
}

abstract interface class AiConversationalRepository {
  Future<AiChatResultDto> chatWithContext({
    required String bearerToken,
    required String message,
    int? maxBudget,
    bool? includeUnavailable,
    required AiConversationContextDto context,
  });
}

class HttpAiRepository implements AiRepository, AiConversationalRepository {
  const HttpAiRepository(this._client);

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
    int? maxBudget,
    bool? includeUnavailable,
  }) => _chat(
    bearerToken: bearerToken,
    message: message,
    maxBudget: maxBudget,
    includeUnavailable: includeUnavailable,
  );

  @override
  Future<AiChatResultDto> chatWithContext({
    required String bearerToken,
    required String message,
    int? maxBudget,
    bool? includeUnavailable,
    required AiConversationContextDto context,
  }) => _chat(
    bearerToken: bearerToken,
    message: message,
    maxBudget: maxBudget,
    includeUnavailable: includeUnavailable,
    context: context,
  );

  Future<AiChatResultDto> _chat({
    required String bearerToken,
    required String message,
    int? maxBudget,
    bool? includeUnavailable,
    AiConversationContextDto? context,
  }) async {
    return AiChatResultDto.fromJson(
      _requireMap(
        await _client.postJson(
          '/ai/chat',
          bearerToken: bearerToken,
          body: <String, Object?>{
            'message': message.trim(),
            'max_budget': ?maxBudget,
            'include_unavailable': ?includeUnavailable,
            if (context != null) 'conversation_context': context.toJson(),
          },
        ),
      ),
    );
  }

  @override
  Future<AiCatalogRecommendationsDto> recommendCatalog({
    required String bearerToken,
    String query = '',
    int? maxBudget,
    bool includeUnavailable = false,
  }) async {
    final trimmed = query.trim();
    return AiCatalogRecommendationsDto.fromJson(
      _requireMap(
        await _client.getJson(
          '/ai/recommendations',
          bearerToken: bearerToken,
          deduplicate: true,
          queryParameters: <String, String>{
            if (trimmed.isNotEmpty) 'q': trimmed,
            if (maxBudget != null) 'max_budget': '$maxBudget',
            if (includeUnavailable) 'include_unavailable': 'true',
          },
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
