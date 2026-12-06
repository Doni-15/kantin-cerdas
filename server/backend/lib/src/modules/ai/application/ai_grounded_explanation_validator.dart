import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_grounded_explanation.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';

/// Verifies every optional G2-Lite metadata tag against freshly verified DB
/// cards and active constraints. Unsupported non-essential tags degrade cleanly
/// (dropped to null/none) so valid verified recommendations are preserved,
/// while invalid IDs, hard constraints, fresh DB verification, and safety
/// violations remain strictly fail-closed in the service/parser.
AiGroundedExplanation sanitizeGroundedExplanation(
  AiGroundedExplanation plan,
  List<AiMenuRecommendation> cards, {
  int? minPrice,
  required int? maxBudget,
  required List<String> preferences,
  List<String> preferenceTraits = const [],
  required String? category,
  String? stallName,
  String? prompt,
}) {
  if (cards.isEmpty) return const AiGroundedExplanation();

  final distinctCategories = cards
      .map((c) => c.category.trim().toLowerCase())
      .toSet();
  final distinctStalls = cards.map((c) => c.stall.id).toSet();
  final hasWaitEstimates = cards.any((c) => c.stall.waitMinutes > 0);
  final boundsSatisfied =
      (maxBudget != null || minPrice != null) &&
      cards.every(
        (c) =>
            (minPrice == null || c.price >= minPrice) &&
            (maxBudget == null || c.price <= maxBudget),
      );

  final rationale = switch (plan.selectionRationale) {
    AiG2SelectionRationale.budgetMatch when boundsSatisfied =>
      AiG2SelectionRationale.budgetMatch,
    AiG2SelectionRationale.categoryVariety
        when distinctCategories.length >= 2 =>
      AiG2SelectionRationale.categoryVariety,
    AiG2SelectionRationale.stallVariety when distinctStalls.length >= 2 =>
      AiG2SelectionRationale.stallVariety,
    AiG2SelectionRationale.comparisonPick when cards.length >= 2 =>
      AiG2SelectionRationale.comparisonPick,
    AiG2SelectionRationale.directMatch => AiG2SelectionRationale.directMatch,
    _ => null,
  };

  final focus = switch (plan.comparisonFocus) {
    AiG2ComparisonFocus.price when cards.length >= 2 =>
      AiG2ComparisonFocus.price,
    AiG2ComparisonFocus.category when cards.length >= 2 =>
      AiG2ComparisonFocus.category,
    AiG2ComparisonFocus.stall when distinctStalls.length >= 2 =>
      AiG2ComparisonFocus.stall,
    AiG2ComparisonFocus.waitEstimate when hasWaitEstimates =>
      AiG2ComparisonFocus.waitEstimate,
    _ => AiG2ComparisonFocus.none,
  };

  final lowerPrompt = (prompt ?? '').toLowerCase();
  const tasteTraits = {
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
  };
  const portionTraits = {'mengenyangkan', 'porsi_besar'};
  const prepTraits = {'cepat_saji', 'praktis', 'dibawa_pulang'};

  final hasTasteCue =
      preferences.contains('taste') ||
      preferenceTraits.any(tasteTraits.contains) ||
      RegExp(
        r'\b(?:rasa|pedas|pedes|manis|gurih|segar|seger|renyah|krispi|berkuah|kuah|hangat|anget|dingin|enak|tidak\s+pedas)\b',
      ).hasMatch(lowerPrompt);
  final hasPortionCue =
      preferences.contains('satiety') ||
      preferenceTraits.any(portionTraits.contains) ||
      RegExp(
        r'\b(?:porsi|kenyang|mengenyangkan|lapar|laper|belum\s+makan|keroncongan|jumbo)\b',
      ).hasMatch(lowerPrompt);
  final hasPrepCue =
      focus == AiG2ComparisonFocus.waitEstimate ||
      preferences.contains('convenience') ||
      preferenceTraits.any(prepTraits.contains) ||
      RegExp(
        r'\b(?:cepat|buru[- ]buru|antre|antrean|waktu\s+tunggu|lama|praktis|sebentar)\b',
      ).hasMatch(lowerPrompt);

  final qualifiers = <AiG2Qualifier>[];
  for (final q in plan.qualifiers) {
    final allowed = switch (q) {
      AiG2Qualifier.tasteUnverified => hasTasteCue,
      AiG2Qualifier.portionUnverified => hasPortionCue,
      AiG2Qualifier.prepTimeEstimateOnly => hasPrepCue && hasWaitEstimates,
    };
    if (allowed && !qualifiers.contains(q)) {
      qualifiers.add(q);
    }
  }
  if (focus == AiG2ComparisonFocus.waitEstimate &&
      hasWaitEstimates &&
      !qualifiers.contains(AiG2Qualifier.prepTimeEstimateOnly)) {
    qualifiers.add(AiG2Qualifier.prepTimeEstimateOnly);
  }

  final followUp = switch (plan.followUpSlot) {
    AiG2FollowUpSlot.budget when maxBudget == null && minPrice == null =>
      AiG2FollowUpSlot.budget,
    AiG2FollowUpSlot.category when category == null =>
      AiG2FollowUpSlot.category,
    AiG2FollowUpSlot.stall when stallName == null => AiG2FollowUpSlot.stall,
    _ => AiG2FollowUpSlot.none,
  };

  return AiGroundedExplanation(
    selectionRationale: rationale,
    comparisonFocus: focus,
    qualifiers: List<AiG2Qualifier>.unmodifiable(qualifiers),
    followUpSlot: followUp,
  );
}
