import 'dart:convert';

enum AiConversationTopic { catalog, culinary }

/// An untrusted, bounded wire snapshot. Never persisted or treated as facts.
final class AiConversationContextDto {
  AiConversationContextDto._(this._wire, this.topic, this.refs, this.presented);
  factory AiConversationContextDto.empty() =>
      AiConversationContextDto._({'v': 1, 'state': null}, null, const [], 0);

  final Map<String, Object?> _wire;
  final AiConversationTopic? topic;
  final List<String> refs;
  final int presented;

  Map<String, Object?> toJson() =>
      Map<String, Object?>.from(jsonDecode(jsonEncode(_wire)) as Map);

  static AiConversationContextDto? tryFromJson(Object? raw) {
    try {
      if (raw is! Map ||
          !_keys(raw, {'v', 'state'}) ||
          raw['v'] is! int ||
          raw['v'] != 1 ||
          utf8.encode(jsonEncode(raw)).length > 4096) {
        return null;
      }
      final wire = Map<String, Object?>.from(
        jsonDecode(jsonEncode(raw)) as Map,
      );
      final state = wire['state'];
      if (state == null) return AiConversationContextDto.empty();
      if (state is! Map ||
          state['last_active_at_ms'] is! int ||
          (state['last_active_at_ms'] as int) < 0 ||
          state['safety_scope'] is! bool ||
          !const {'none', 'reference', 'scope'}.contains(state['pending'])) {
        return null;
      }
      const common = {'topic', 'last_active_at_ms', 'safety_scope', 'pending'};
      if (state['topic'] == 'culinary') {
        final hint = state['topic_hint'];
        if (!_keys(state, {...common, 'topic_hint'}) ||
            hint is! String ||
            hint.trim().isEmpty ||
            hint.length > 200) {
          return null;
        }
        return AiConversationContextDto._(
          wire,
          AiConversationTopic.culinary,
          const [],
          0,
        );
      }
      if (state['topic'] != 'catalog' ||
          !_keys(state, {
            ...common,
            'mode',
            'filters',
            'preferences',
            'refs',
            'presented',
            'focus',
          }) ||
          !const {
            'list',
            'recommendation',
            'reference',
          }.contains(state['mode'])) {
        return null;
      }
      final refs = state['refs'];
      final presented = state['presented'];
      final focus = state['focus'];
      final prefs = state['preferences'];
      final filters = state['filters'];
      if (refs is! List ||
          refs.length > 50 ||
          refs.any(
            (r) =>
                r is! String ||
                !RegExp(
                  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
                ).hasMatch(r),
          ) ||
          refs.toSet().length != refs.length ||
          presented is! int ||
          presented < 0 ||
          presented > refs.length ||
          (focus != null &&
              (focus is! int || focus < 1 || focus > presented)) ||
          prefs is! List ||
          prefs.toSet().length != prefs.length ||
          prefs.any(
            (p) => !const {
              'meal_context',
              'value',
              'convenience',
              'satiety',
              'taste',
              'subjective',
            }.contains(p),
          ) ||
          filters is! Map ||
          !_keys(filters, {
            'keyword',
            'category',
            'stall_name',
            'exact_name',
            'max_price',
            'sort',
            'extreme',
            'include_unavailable',
            'requested_count',
          }) ||
          filters['keyword'] is! String ||
          (filters['keyword'] as String).length > 500 ||
          !const {
            null,
            'makanan',
            'makanan utama',
            'makanan berat',
            'makanan ringan',
            'makanan penutup',
            'camilan',
            'minuman',
          }.contains(filters['category']) ||
          !const {'price_asc', 'price_desc'}.contains(filters['sort']) ||
          filters['extreme'] is! bool ||
          filters['include_unavailable'] is! bool ||
          !_optionalText(filters['stall_name']) ||
          !_optionalText(filters['exact_name']) ||
          !_optionalInt(filters['max_price'], 0, 100000000) ||
          !_optionalInt(filters['requested_count'], 1, 50)) {
        return null;
      }
      return AiConversationContextDto._(
        wire,
        AiConversationTopic.catalog,
        List<String>.unmodifiable(refs.cast<String>()),
        presented,
      );
    } catch (_) {
      return null;
    }
  }

  AiConversationContextDto disclose(int count) {
    if (topic != AiConversationTopic.catalog ||
        count <= presented ||
        count > refs.length) {
      return this;
    }
    final wire = toJson();
    (wire['state'] as Map)['presented'] = count;
    return tryFromJson(wire) ?? this;
  }

  static bool _keys(Map m, Set<String> keys) =>
      m.length == keys.length && m.keys.every(keys.contains);
  static bool _optionalText(Object? value) =>
      value == null ||
      (value is String && value.trim().isNotEmpty && value.length <= 120);
  static bool _optionalInt(Object? value, int min, int max) =>
      value == null || (value is int && value >= min && value <= max);
}
