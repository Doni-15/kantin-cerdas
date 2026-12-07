import 'package:kantin_cerdas/features/ai/data/models/ai_models.dart';

enum AiMessageSender { user, assistant }

/// Satu pesan percakapan Bow Wow pada `UI-AI-001`.
class AiChatMessage {
  const AiChatMessage({
    required this.id,
    required this.sender,
    required this.text,
    required this.createdAt,
    this.expiresAt,
    this.turnIndex,
    this.status,
    this.recommendations = const [],
    this.isHistoricalSnapshot = false,
  });

  final String id;
  final AiMessageSender sender;
  final String text;
  final DateTime createdAt;
  final DateTime? expiresAt;
  final int? turnIndex;
  final AiResponseStatus? status;
  final List<AiMenuRecommendationDto> recommendations;

  /// Bernilai `true` untuk pesan yang dimuat ulang dari riwayat server atau cache lokal
  /// sehingga kartu rekomendasi menandai harga/status sebagai snapshot saat percakapan.
  final bool isHistoricalSnapshot;

  bool isExpiredAt(DateTime nowUtc) =>
      expiresAt != null && !expiresAt!.toUtc().isAfter(nowUtc);

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'sender': sender.name,
    'text': text,
    'created_at': createdAt.toUtc().toIso8601String(),
    if (expiresAt != null) 'expires_at': expiresAt!.toUtc().toIso8601String(),
    'turn_index': ?turnIndex,
    'status': ?status?.wireValue,
    'recommendations': [for (final item in recommendations) item.toJson()],
  };

  static AiChatMessage? tryFromJson(Map<String, Object?> json) {
    final id = (json['id'] as String?)?.trim() ?? '';
    final senderRaw = (json['sender'] as String?)?.trim() ?? '';
    final text = (json['text'] as String?) ?? '';
    final createdRaw = (json['created_at'] as String?)?.trim() ?? '';
    final createdAt = DateTime.tryParse(createdRaw);
    if (id.isEmpty || text.trim().isEmpty || createdAt == null) {
      return null;
    }
    final sender = switch (senderRaw) {
      'user' => AiMessageSender.user,
      'assistant' => AiMessageSender.assistant,
      _ => null,
    };
    if (sender == null) return null;
    final statusRaw = (json['status'] as String?)?.trim();
    final rawRecs = json['recommendations'];
    final recs = rawRecs is List
        ? rawRecs
              .whereType<Map<dynamic, dynamic>>()
              .map(
                (e) => AiMenuRecommendationDto.fromJson(
                  Map<String, Object?>.from(e),
                ),
              )
              .toList()
        : const <AiMenuRecommendationDto>[];
    final rawTurn = json['turn_index'];
    final turnIndex = rawTurn is num ? rawTurn.toInt() : null;
    final expiresRaw = (json['expires_at'] as String?)?.trim();
    final expiresAt = expiresRaw == null || expiresRaw.isEmpty
        ? null
        : DateTime.tryParse(expiresRaw)?.toUtc();
    return AiChatMessage(
      id: id,
      sender: sender,
      text: text,
      createdAt: createdAt.toUtc(),
      expiresAt: expiresAt,
      turnIndex: turnIndex,
      status: statusRaw == null || statusRaw.isEmpty
          ? null
          : AiResponseStatus.fromWireValue(statusRaw),
      recommendations: recs,
      isHistoricalSnapshot: true,
    );
  }

  /// Memparsing pesan tersimpan dari server (`GET /v1/ai/conversations/:id/messages`).
  static AiChatMessage? tryFromServerJson(Map<String, Object?> json) {
    final id = (json['id'] as String?)?.trim() ?? '';
    final roleRaw = (json['role'] as String?)?.trim() ?? '';
    final content = (json['content'] as String?) ?? '';
    final createdRaw = (json['created_at'] as String?)?.trim() ?? '';
    final createdAt = DateTime.tryParse(createdRaw);
    if (id.isEmpty || content.trim().isEmpty || createdAt == null) return null;
    final sender = switch (roleRaw) {
      'user' => AiMessageSender.user,
      'assistant' => AiMessageSender.assistant,
      _ => null,
    };
    if (sender == null) return null;
    final rawRecs = json['recommendations'];
    final recs = rawRecs is List
        ? rawRecs
              .whereType<Map<dynamic, dynamic>>()
              .map(
                (e) => AiMenuRecommendationDto.fromJson(
                  Map<String, Object?>.from(e),
                ),
              )
              .toList()
        : const <AiMenuRecommendationDto>[];
    final rawTurn = json['turn_index'];
    final expiresRaw = (json['expires_at'] as String?)?.trim();
    final expiresAt = expiresRaw == null || expiresRaw.isEmpty
        ? null
        : DateTime.tryParse(expiresRaw)?.toUtc();
    return AiChatMessage(
      id: id,
      sender: sender,
      text: content,
      createdAt: createdAt.toUtc(),
      expiresAt: expiresAt,
      turnIndex: rawTurn is num ? rawTurn.toInt() : null,
      status: sender == AiMessageSender.assistant
          ? AiResponseStatus.aiResponse
          : null,
      recommendations: recs,
      isHistoricalSnapshot: true,
    );
  }
}
