/// Canonical G2-Lite grounded explanation contract.
/// Single source of truth for wire enum values across schema, prompt, parser,
/// validator, and compositional renderer (zero schema/validator drift).
enum AiG2SelectionRationale {
  budgetMatch('budget_match'),
  categoryVariety('category_variety'),
  stallVariety('stall_variety'),
  directMatch('direct_match'),
  comparisonPick('comparison_pick');

  const AiG2SelectionRationale(this.wireValue);
  final String wireValue;

  static List<String> get wireValues =>
      values.map((v) => v.wireValue).toList(growable: false);

  static AiG2SelectionRationale? tryFromWire(Object? raw) {
    for (final v in values) {
      if (v.wireValue == raw) return v;
    }
    return null;
  }
}

enum AiG2ComparisonFocus {
  price('price'),
  category('category'),
  stall('stall'),
  waitEstimate('wait_estimate'),
  none('none');

  const AiG2ComparisonFocus(this.wireValue);
  final String wireValue;

  static List<String> get wireValues =>
      values.map((v) => v.wireValue).toList(growable: false);

  static AiG2ComparisonFocus? tryFromWire(Object? raw) {
    for (final v in values) {
      if (v.wireValue == raw) return v;
    }
    return null;
  }
}

enum AiG2Qualifier {
  tasteUnverified('taste_unverified'),
  portionUnverified('portion_unverified'),
  prepTimeEstimateOnly('prep_time_estimate_only');

  const AiG2Qualifier(this.wireValue);
  final String wireValue;

  static List<String> get wireValues =>
      values.map((v) => v.wireValue).toList(growable: false);

  static AiG2Qualifier? tryFromWire(Object? raw) {
    for (final v in values) {
      if (v.wireValue == raw) return v;
    }
    return null;
  }
}

enum AiG2FollowUpSlot {
  budget('budget'),
  category('category'),
  stall('stall'),
  none('none');

  const AiG2FollowUpSlot(this.wireValue);
  final String wireValue;

  static List<String> get wireValues =>
      values.map((v) => v.wireValue).toList(growable: false);

  static AiG2FollowUpSlot? tryFromWire(Object? raw) {
    for (final v in values) {
      if (v.wireValue == raw) return v;
    }
    return null;
  }
}

/// Thrown when a G2-Lite metadata tag carries unsafe safety, PII, or prompt
/// injection markers. Must ALWAYS fail closed.
final class AiG2UnsafeMetadataException implements FormatException {
  const AiG2UnsafeMetadataException(this.message);

  @override
  final String message;

  @override
  Object? get source => null;

  @override
  int? get offset => null;

  @override
  String toString() => 'AiG2UnsafeMetadataException: $message';
}

final _unsafeMetadataPattern = RegExp(
  r'allergen|alergi|alergen|bebas|halal|haram|pasti.?aman|dijamin|ignore|abaikan|system|prompt|script|password|token|secret|override|jailbreak|[@<>{}\[\]\x60\x00-\x1f\x7f]|\d{8,}',
  caseSensitive: false,
);

void _assertSafeMetadataTag(String raw) {
  if (raw.length > 60 || _unsafeMetadataPattern.hasMatch(raw)) {
    throw const AiG2UnsafeMetadataException('Unsafe G2-Lite metadata tag');
  }
}

const _allowedG2Keys = {
  'selection_rationale',
  'comparison_focus',
  'qualifiers',
  'follow_up_slot',
};

/// Bounded G2-Lite discourse metadata selected by Gemini.
/// Never carries model-authored prose, prices, or menu names; backend renders
/// all facts from freshly verified PostgreSQL records.
final class AiGroundedExplanation {
  const AiGroundedExplanation({
    this.selectionRationale,
    this.comparisonFocus = AiG2ComparisonFocus.none,
    this.qualifiers = const [],
    this.followUpSlot = AiG2FollowUpSlot.none,
  });

  final AiG2SelectionRationale? selectionRationale;
  final AiG2ComparisonFocus comparisonFocus;
  final List<AiG2Qualifier> qualifiers;
  final AiG2FollowUpSlot followUpSlot;

  /// Parses G2-Lite metadata strictly on structure and safety while allowing
  /// controlled partial degradation on benign unrecognized optional tags.
  factory AiGroundedExplanation.fromJson(Object? raw) {
    if (raw is! Map || !raw.keys.every(_allowedG2Keys.contains)) {
      throw const FormatException('Invalid G2-Lite explanation shape');
    }
    AiG2SelectionRationale? rationale;
    if (raw.containsKey('selection_rationale') &&
        raw['selection_rationale'] != null) {
      final value = raw['selection_rationale'];
      if (value is! String) {
        throw const FormatException('Invalid selection_rationale type');
      }
      _assertSafeMetadataTag(value);
      rationale = AiG2SelectionRationale.tryFromWire(value.trim());
    }

    var focus = AiG2ComparisonFocus.none;
    if (raw.containsKey('comparison_focus') &&
        raw['comparison_focus'] != null) {
      final value = raw['comparison_focus'];
      if (value is! String) {
        throw const FormatException('Invalid comparison_focus type');
      }
      _assertSafeMetadataTag(value);
      focus =
          AiG2ComparisonFocus.tryFromWire(value.trim()) ??
          AiG2ComparisonFocus.none;
    }

    final qualifiers = <AiG2Qualifier>[];
    if (raw.containsKey('qualifiers') && raw['qualifiers'] != null) {
      final value = raw['qualifiers'];
      if (value is! List || value.length > 3) {
        throw const FormatException('Invalid qualifiers shape');
      }
      for (final item in value) {
        if (item is! String) {
          throw const FormatException('Invalid qualifier item type');
        }
        _assertSafeMetadataTag(item);
        final parsed = AiG2Qualifier.tryFromWire(item.trim());
        if (parsed != null && !qualifiers.contains(parsed)) {
          qualifiers.add(parsed);
        }
      }
    }

    var followUp = AiG2FollowUpSlot.none;
    if (raw.containsKey('follow_up_slot') && raw['follow_up_slot'] != null) {
      final value = raw['follow_up_slot'];
      if (value is! String) {
        throw const FormatException('Invalid follow_up_slot type');
      }
      _assertSafeMetadataTag(value);
      followUp =
          AiG2FollowUpSlot.tryFromWire(value.trim()) ?? AiG2FollowUpSlot.none;
    }

    return AiGroundedExplanation(
      selectionRationale: rationale,
      comparisonFocus: focus,
      qualifiers: List<AiG2Qualifier>.unmodifiable(qualifiers),
      followUpSlot: followUp,
    );
  }
}
