import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_grounded_explanation.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';

/// Reject an entire discourse if any claimed relation is unsupported.
bool validateGroundedExplanation(
  AiGroundedExplanation plan,
  List<AiMenuRecommendation> cards, {
  required int? maxBudget,
  required List<String> preferences,
  required String? category,
}) =>
    groundedExplanationFailure(
      plan,
      cards,
      maxBudget: maxBudget,
      preferences: preferences,
      category: category,
    ) ==
    null;

/// Fixed diagnostic codes only; never echo model output or user data.
String? groundedExplanationFailure(
  AiGroundedExplanation plan,
  List<AiMenuRecommendation> cards, {
  required int? maxBudget,
  required List<String> preferences,
  required String? category,
}) {
  if (plan.clauses.isEmpty || plan.clauses.length > 8 || cards.isEmpty) {
    return 'response_g2_shape';
  }
  final evidence = {for (final card in cards) card.id.toLowerCase(): card};
  final seen = <String>{};
  var factualCount = 0;
  for (final c in plan.clauses) {
    if (c.refs.any((r) => !evidence.containsKey(r))) {
      return 'response_g2_unknown_ref';
    }
    if (!seen.add(
      '${c.act.name}:${c.relation?.name}:${c.refs.join(',')}:${c.slot?.name}',
    )) {
      return 'response_g2_duplicate_clause';
    }
    final r = [for (final id in c.refs) evidence[id]!];
    if (c.act == AiExplanationAct.askNext) {
      if (c.refs.isNotEmpty ||
          c.relation != null ||
          c.basis != null ||
          c.link != null ||
          c.slot == null ||
          (c.slot == AiQuestionSlot.budget && maxBudget != null) ||
          (c.slot == AiQuestionSlot.category && category != null) ||
          c != plan.clauses.last) {
        return 'response_g2_ask_next';
      }
      continue;
    }
    if (c.slot != null || c.relation == null) {
      return 'response_g2_missing_relation';
    }
    if (c.act == AiExplanationAct.qualify) {
      if (c.refs.isNotEmpty ||
          c.basis != null ||
          !switch (c.relation!) {
            AiExplanationRelation.unknownTastePortion => preferences.any(
              const {'taste', 'satiety', 'subjective'}.contains,
            ),
            AiExplanationRelation.unknownPreparationTime =>
              preferences.contains('convenience') ||
                  preferences.contains('meal_context'),
            _ => false,
          }) {
        return 'response_g2_qualifier';
      }
      continue;
    }
    if (c.act == AiExplanationAct.recommendIf) {
      if (c.basis != 'value' ||
          !(preferences.contains('value') || maxBudget != null) ||
          !const {
            AiExplanationRelation.withinBudget,
            AiExplanationRelation.lowerPrice,
            AiExplanationRelation.budgetRemaining,
          }.contains(c.relation)) {
        return 'response_g2_conditional_basis';
      }
    } else if (c.basis != null) {
      return 'response_g2_unexpected_basis';
    }
    final rel = c.relation!;
    final comparative = const {
      AiExplanationRelation.cheaperThan,
      AiExplanationRelation.equalPrice,
      AiExplanationRelation.priceDifference,
      AiExplanationRelation.sameCategory,
      AiExplanationRelation.differentStall,
    }.contains(rel);
    if (comparative != (c.act == AiExplanationAct.compare)) {
      return 'response_g2_comparison_act';
    }
    if (c.act == AiExplanationAct.orient &&
        rel != AiExplanationRelation.compareOptions) {
      return 'response_g2_orientation';
    }
    final valid = switch (rel) {
      AiExplanationRelation.withinBudget =>
        r.length == 1 && maxBudget != null && r.single.price <= maxBudget,
      AiExplanationRelation.availableNow =>
        r.length == 1 &&
            r.single.isOrderable &&
            r.single.isAvailable &&
            r.single.stall.isOpen &&
            r.single.stall.ownerIsActive,
      AiExplanationRelation.lowerPrice =>
        r.length == 1 && cards.any((m) => m.price > r.single.price),
      AiExplanationRelation.compareOptions => r.isEmpty && cards.length > 1,
      AiExplanationRelation.cheaperThan =>
        r.length == 2 && r[0].price < r[1].price,
      AiExplanationRelation.equalPrice =>
        r.length == 2 && r[0].price == r[1].price,
      AiExplanationRelation.priceDifference => r.length == 2,
      AiExplanationRelation.budgetRemaining =>
        r.length == 1 && maxBudget != null && r.single.price <= maxBudget,
      AiExplanationRelation.sameCategory =>
        r.length == 2 &&
            r[0].category.toLowerCase() == r[1].category.toLowerCase(),
      AiExplanationRelation.differentStall =>
        r.length == 2 && r[0].stall.id != r[1].stall.id,
      _ => false,
    };
    if (!valid) return 'response_g2_false_predicate';
    if (rel != AiExplanationRelation.compareOptions) factualCount++;
  }
  return factualCount > 0 ? null : 'response_g2_no_factual_clause';
}
