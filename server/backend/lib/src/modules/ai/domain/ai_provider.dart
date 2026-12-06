import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_grounded_explanation.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider_config.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';

enum AiProviderErrorKind {
  disabled,
  invalidConfig,
  invalidRequest,
  rateLimited,
  timeout,
  serverError,
  invalidOutput,
  networkError,
}

class AiProviderException implements Exception {
  const AiProviderException(
    this.kind,
    this.message, {
    this.uncertainOutcome = false,
    this.diagnosticCode,
  });

  final AiProviderErrorKind kind;
  final String message;
  final bool uncertainOutcome;

  /// Internal, fixed diagnostic identifier; never raw model text.
  final String? diagnosticCode;

  @override
  String toString() => 'AiProviderException(${kind.name}: $message)';
}

class AiProviderRequest {
  const AiProviderRequest({
    required this.sanitizedPrompt,
    required this.isGeneralCulinaryQuery,
    required this.hasAllergenOrNutritionQuery,
    required this.includeUnavailable,
    required this.catalogCandidates,
    this.minPrice,
    this.maxBudget,
    this.strictMaxBudget = false,
    this.activeCategory,
    this.activeStallName,
    this.excludeTerms = const [],
    this.safeDescriptions = const {},
    this.safeBlocks = const {},
    this.maxRecommendations = 5,
    this.preferences = const [],
    this.preferenceTraits = const [],
    this.conversationEnabled = false,
    this.culinaryTopicHint,
  });

  final String sanitizedPrompt;
  final bool conversationEnabled;
  final String? culinaryTopicHint;
  final int? minPrice;
  final int? maxBudget;
  final bool strictMaxBudget;
  final String? activeCategory;
  final String? activeStallName;
  final List<String> excludeTerms;

  /// Pre-screened <=50-char untrusted Owner descriptions keyed by menu ID.
  /// Entries that failed screening are omitted (never drop valid cards).
  final Map<String, String> safeDescriptions;

  /// Pre-screened <=60-char untrusted Owner stall blocks keyed by menu ID.
  /// Entries that failed screening are omitted (never drop valid cards).
  final Map<String, String> safeBlocks;
  final int maxRecommendations;
  final List<String> preferences;
  final List<String> preferenceTraits;
  final bool isGeneralCulinaryQuery;
  final bool hasAllergenOrNutritionQuery;
  final bool includeUnavailable;
  final List<AiMenuRecommendation> catalogCandidates;
}

class AiProviderReply {
  const AiProviderReply({
    required this.replyText,
    required this.recommendedMenuIds,
    required this.isGeneralCulinary,
    required this.hasUncertaintyNotice,
    this.recommendationReasons = const {},
    this.explanation,
    this.topicHint,
  });

  final String replyText;
  final AiGroundedExplanation? explanation;
  final String? topicHint;
  final List<String> recommendedMenuIds;
  final bool isGeneralCulinary;
  final bool hasUncertaintyNotice;

  /// Model-selected reasons. The service independently verifies all predicates.
  final Map<String, List<String>> recommendationReasons;
}

abstract class AiProvider {
  String get providerId;
  String get modelName;
  AiActivationCheck checkActivation();
  bool get isReady;
  Future<AiProviderReply> generateReply(AiProviderRequest request);
}
