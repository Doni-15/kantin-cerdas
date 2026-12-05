/// A discourse plan, not provider prose. Every relation must be verified.
enum AiExplanationAct {
  orient,
  recommendIf,
  compare,
  explain,
  qualify,
  askNext,
}

enum AiExplanationRelation {
  withinBudget,
  availableNow,
  lowerPrice,
  compareOptions,
  cheaperThan,
  equalPrice,
  priceDifference,
  budgetRemaining,
  sameCategory,
  differentStall,
  unknownTastePortion,
  unknownPreparationTime,
}

enum AiDiscourseLink { kalau, karena, sedangkan, namun, selainItu, jadi }

enum AiQuestionSlot { budget, category }

String explanationWire(Enum v) =>
    v.name.replaceAllMapped(RegExp(r'[A-Z]'), (m) => '_${m[0]!.toLowerCase()}');

final class AiExplanationClause {
  const AiExplanationClause({
    required this.act,
    required this.refs,
    this.relation,
    this.basis,
    this.link,
    this.slot,
  });
  final AiExplanationAct act;
  final List<String> refs;
  final AiExplanationRelation? relation;
  final String? basis;
  final AiDiscourseLink? link;
  final AiQuestionSlot? slot;
}

final class AiGroundedExplanation {
  const AiGroundedExplanation(this.clauses);
  final List<AiExplanationClause> clauses;
  factory AiGroundedExplanation.fromJson(Object? raw) {
    if (raw is! Map || raw.length != 1 || raw['clauses'] is! List) {
      throw const FormatException('Invalid explanation object');
    }
    final clauses = raw['clauses'] as List;
    if (clauses.isEmpty || clauses.length > 8) {
      throw const FormatException('Invalid clause count');
    }
    final decoded = <AiExplanationClause>[];
    for (final c in clauses) {
      if (c is! Map ||
          !c.containsKey('act') ||
          !c.keys.every(
            const {'act', 'refs', 'relation', 'basis', 'link', 'slot'}.contains,
          )) {
        throw const FormatException('Invalid clause fields');
      }
      final ids = c['refs'] ?? const [];
      final uuid = RegExp(
        r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
      );
      if (ids is! List ||
          ids.length > 2 ||
          ids.any((id) => id is! String || !uuid.hasMatch(id))) {
        throw const FormatException('Invalid clause references');
      }
      final refs = ids.cast<String>().map((id) => id.toLowerCase()).toList();
      if (refs.toSet().length != refs.length) {
        throw const FormatException('Duplicate clause references');
      }
      final basis = c['basis'];
      if (basis != null &&
          (basis is! String ||
              !const {
                'meal_context',
                'value',
                'convenience',
                'satiety',
                'taste',
                'subjective',
              }.contains(basis))) {
        throw const FormatException('Invalid basis');
      }
      decoded.add(
        AiExplanationClause(
          act: _fromWire(c['act'], AiExplanationAct.values),
          refs: List.unmodifiable(refs),
          relation: c['relation'] == null
              ? null
              : _fromWire(c['relation'], AiExplanationRelation.values),
          basis: basis as String?,
          link: c['link'] == null
              ? null
              : _fromWire(c['link'], AiDiscourseLink.values),
          slot: c['slot'] == null
              ? null
              : _fromWire(c['slot'], AiQuestionSlot.values),
        ),
      );
    }
    return AiGroundedExplanation(List.unmodifiable(decoded));
  }
}

T _fromWire<T extends Enum>(Object? raw, List<T> allowed) {
  for (final v in allowed) {
    if (explanationWire(v) == raw) return v;
  }
  throw const FormatException('Invalid discourse enum');
}
