import 'dart:convert';

enum AiConversationTopic { catalog, culinary }

const _canonicalPreferenceTraits = {
  'berkuah',
  'kering',
  'hangat',
  'dingin',
  'segar',
  'pedas',
  'tidak_pedas',
  'manis',
  'gurih',
  'renyah',
  'ringan',
  'goreng',
  'bakar',
  'rebus',
  'kukus',
  'mengenyangkan',
  'porsi_besar',
  'cepat_saji',
  'praktis',
  'dibawa_pulang',
  'sarapan',
  'makan_siang',
  'makan_sore',
  'makan_malam',
  'bekal',
  'hemat',
};

/// An untrusted, bounded wire snapshot. Never persisted or treated as facts.
/// Supports strict schema v1 (legacy), strict schema v2, and negotiated v3.
final class AiConversationContextDto {
  AiConversationContextDto._(
    this._wire,
    this.version,
    this.topic,
    this.refs,
    this.presented,
  );

  factory AiConversationContextDto.empty({int version = 1}) {
    final safeVersion = version == 3
        ? 3
        : version == 2
        ? 2
        : 1;
    return AiConversationContextDto._(
      {'v': safeVersion, 'state': null},
      safeVersion,
      null,
      const [],
      0,
    );
  }

  final Map<String, Object?> _wire;
  final int version;
  final AiConversationTopic? topic;
  final List<String> refs;
  final int presented;

  Map<String, Object?> toJson() =>
      Map<String, Object?>.from(jsonDecode(jsonEncode(_wire)) as Map);

  bool get hasV2OnlyConstraints {
    if (version < 2 || topic != AiConversationTopic.catalog) return false;
    final state = _wire['state'];
    if (state is! Map) return false;
    final filters = state['filters'];
    if (filters is! Map) return false;
    final exclude = filters['exclude_terms'];
    return filters['min_price'] != null ||
        (exclude is List && exclude.isNotEmpty) ||
        filters['availability_mode'] == 'unavailable_only';
  }

  /// Safely converts this envelope to strict v1 when possible.
  /// Returns `null` (fail closed) if v2-only hard constraints would be lost.
  AiConversationContextDto? downgradeToV1() => downgradeToVersion(1);

  /// Safely downgrades to [targetVersion] (`1` or `2`).
  /// - `v3 -> v2`: drops soft `preference_traits` while preserving all v2 hard constraints.
  /// - `v3/v2 -> v1`: fails closed (`null`) if v2-only hard constraints would be lost;
  ///   otherwise preserves all v1-representable hard constraints.
  AiConversationContextDto? downgradeToVersion(int targetVersion) {
    final safeTarget = targetVersion == 2 ? 2 : 1;
    if (version <= safeTarget) return this;
    if (topic == null) {
      return AiConversationContextDto.empty(version: safeTarget);
    }
    if (safeTarget == 1 && hasV2OnlyConstraints) return null;
    final wire = toJson();
    wire['v'] = safeTarget;
    if (topic == AiConversationTopic.catalog) {
      final state = wire['state'] as Map<String, Object?>;
      if (version == 3) {
        state.remove('preference_traits');
      }
      if (safeTarget == 1) {
        final filters = Map<String, Object?>.from(state['filters'] as Map);
        final availability = filters.remove('availability_mode');
        filters.remove('min_price');
        filters.remove('exclude_terms');
        filters['include_unavailable'] = availability == 'include_unavailable';
        state['filters'] = filters;
      }
    }
    return tryFromJson(wire);
  }

  /// Safely upgrades a strict v1 envelope to strict v2 after capability confirmation.
  AiConversationContextDto? upgradeToV2() => upgradeToVersion(2);

  /// Safely upgrades this envelope to [targetVersion] (`2` or `3`) after capability
  /// confirmation, preserving all existing hard constraints and references.
  AiConversationContextDto? upgradeToVersion(int targetVersion) {
    final safeTarget = targetVersion == 3 ? 3 : 2;
    if (version >= safeTarget) return this;
    if (topic == null) {
      return AiConversationContextDto.empty(version: safeTarget);
    }
    final wire = toJson();
    wire['v'] = safeTarget;
    if (topic == AiConversationTopic.catalog) {
      final state = wire['state'] as Map<String, Object?>;
      if (version == 1) {
        final filters = Map<String, Object?>.from(state['filters'] as Map);
        final includeUnavailable =
            filters.remove('include_unavailable') == true;
        filters['min_price'] = null;
        filters['exclude_terms'] = <String>[];
        filters['availability_mode'] = includeUnavailable
            ? 'include_unavailable'
            : 'orderable_only';
        state['filters'] = filters;
      }
      if (safeTarget == 3) {
        state['preference_traits'] = <String>[];
      }
    }
    return tryFromJson(wire);
  }

  static AiConversationContextDto? tryFromJson(Object? raw) {
    try {
      if (raw is! Map ||
          !_keys(raw, {'v', 'state'}) ||
          raw['v'] is! int ||
          (raw['v'] != 1 && raw['v'] != 2 && raw['v'] != 3) ||
          utf8.encode(jsonEncode(raw)).length > 4096) {
        return null;
      }
      final version = raw['v'] as int;
      final wire = Map<String, Object?>.from(
        jsonDecode(jsonEncode(raw)) as Map,
      );
      final state = wire['state'];
      if (state == null) {
        return AiConversationContextDto.empty(version: version);
      }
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
          version,
          AiConversationTopic.culinary,
          const [],
          0,
        );
      }
      final expectedCatalogKeys = {
        ...common,
        'mode',
        'filters',
        'preferences',
        if (version == 3) 'preference_traits',
        'refs',
        'presented',
        'focus',
      };
      if (state['topic'] != 'catalog' ||
          !_keys(state, expectedCatalogKeys) ||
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
      if (version == 3) {
        final traits = state['preference_traits'];
        if (traits is! List ||
            traits.length > 6 ||
            traits.toSet().length != traits.length ||
            traits.any((t) => !_canonicalPreferenceTraits.contains(t))) {
          return null;
        }
      }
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
          !_validFilters(filters, version: version)) {
        return null;
      }
      return AiConversationContextDto._(
        wire,
        version,
        AiConversationTopic.catalog,
        List<String>.unmodifiable(refs.cast<String>()),
        presented,
      );
    } catch (_) {
      return null;
    }
  }

  static bool _validFilters(Map filters, {required int version}) {
    final expectedKeys = version >= 2
        ? const {
            'keyword',
            'category',
            'stall_name',
            'exact_name',
            'min_price',
            'max_price',
            'exclude_terms',
            'sort',
            'extreme',
            'availability_mode',
            'requested_count',
          }
        : const {
            'keyword',
            'category',
            'stall_name',
            'exact_name',
            'max_price',
            'sort',
            'extreme',
            'include_unavailable',
            'requested_count',
          };
    if (!_keys(filters, expectedKeys) ||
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
        !_optionalText(filters['stall_name']) ||
        !_optionalText(filters['exact_name']) ||
        !_optionalInt(filters['max_price'], 0, 100000000) ||
        !_optionalInt(filters['requested_count'], 1, 50)) {
      return false;
    }
    if (version == 1) {
      return filters['include_unavailable'] is bool;
    }
    if (!_optionalInt(filters['min_price'], 0, 100000000)) return false;
    final minPrice = filters['min_price'] as int?;
    final maxPrice = filters['max_price'] as int?;
    if (minPrice != null && maxPrice != null && minPrice > maxPrice) {
      return false;
    }
    if (!const {
      'orderable_only',
      'include_unavailable',
      'unavailable_only',
    }.contains(filters['availability_mode'])) {
      return false;
    }
    final excludes = filters['exclude_terms'];
    if (excludes is! List ||
        excludes.length > 6 ||
        excludes.toSet().length != excludes.length ||
        excludes.any(
          (t) =>
              t is! String ||
              t != t.trim() ||
              t != t.toLowerCase() ||
              t.length < 2 ||
              t.length > 60 ||
              !RegExp(r'^[a-z0-9](?:[a-z0-9\s-]*[a-z0-9])?$').hasMatch(t),
        )) {
      return false;
    }
    return true;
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
