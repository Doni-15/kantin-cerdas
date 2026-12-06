import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_input_guard.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_intent_parser.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_text_normalizer.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_catalog_query.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_conversation_context.dart';

enum AiReferenceOperation {
  information,
  compare,
  cheaper,
  safety,
  recommendation,
}

final class AiResolvedTurn {
  const AiResolvedTurn(
    this.analysis,
    this.intent, {
    this.prior,
    this.ordinals = const [],
    this.referenceOperation,
    this.topicHint,
    this.retainAnchor = false,
    this.mergedWithPrior = false,
  });
  final AiInputAnalysis analysis;
  final AiIntent intent;
  final AiSemanticState? prior;
  final List<int> ordinals;
  final AiReferenceOperation? referenceOperation;
  final String? topicHint;
  final bool retainAnchor;
  final bool mergedWithPrior;
}

final _ordinal = RegExp(
  r'\b(?:nomor|no\.?|pilihan|ke-?|yang ke-?)\s*(\d{1,2}|satu|dua|tiga|empat|lima|enam|tujuh|delapan|sembilan|sepuluh|pertama|kedua|ketiga)\b',
);
final _wordOrdinal = RegExp(
  r'\b(pertama|kedua|ketiga|keempat|kelima|keenam|ketujuh|kedelapan|kesembilan|kesepuluh)\b',
);
const _numbers = [
  'satu',
  'dua',
  'tiga',
  'empat',
  'lima',
  'enam',
  'tujuh',
  'delapan',
  'sembilan',
  'sepuluh',
];
int? _number(String t) {
  final n = int.tryParse(t);
  if (n != null) return n;
  if (t == 'pertama') return 1;
  final i = _numbers.indexOf(t.startsWith('ke') ? t.substring(2) : t);
  return i < 0 ? null : i + 1;
}

final _deictic = RegExp(
  r'\b(yang (?:tadi|itu(?!-itu\b)|ini|sama)|menu (?:tadi|itu(?!-itu\b)|ini)|dari itu(?!-itu\b)|pilihan tadi)\b',
);
final _relative = RegExp(
  r'\b(lebih murah|lebih hemat|murahan|di bawah harga itu)\b',
);
final _comparison = RegExp(r'\b(bandingkan|banding|bedanya|beda)\b');
final _correction = RegExp(
  r'\b(ubah|ganti|koreksi|bukan|naikkan|naikin|turunkan|kurangi|sekarang|saja|aja|jadi|menjadi|misal|misalnya|budgetnya|budgetku|anggarannya|anggaranku|uangku|uangnya|danaku|dananya|duitku|duitnya|dompetku|dompetnya)\b',
);
final _topicReset = RegExp(
  r'\b(topik baru|mulai ulang|mulai dari awal|reset percakapan|ganti topik)\b',
);
final _refinementCue = RegExp(
  r'^(?:kalau|kalo|yang|yg|coba|gimana kalau|bagaimana kalau|mau yang|cari yang|pilih yang|pengen yang|ingin yang|ada yang|gak usah|ga usah|nggak usah|tidak usah|ganti|bukan yang|tanpa preferensi|apa aja)\b|\b(?:aja|saja|dong|deh)\b',
);
final _scopeCategory = RegExp(
  r'\b(makanan utama|makanan berat|makanan ringan|makanan penutup|camilan|minuman|makanan)\b',
);
final _culinaryFollowup = RegExp(
  r'\b(asalnya|bedanya|kenapa|mengapa|bagaimana|gimana|prosesnya|resepnya|cara membuatnya|fungsinya|perannya|bahannya|bumbunya)\b',
);
final _catalogTurn = RegExp(
  r'\b(kantin|katalog|menu|harga|tersedia|stok|termurah|termahal|paling murah|dijual|jual)\b',
);
final _safetyFollowup = RegExp(
  r'\b(?:aman|alergi(?:nya)?|alergen(?:nya)?|halal|sertifikasi(?:nya)?|kandungan(?:nya)?|gizi(?:nya)?|nutrisi(?:nya)?|kalori(?:nya)?|protein(?:nya)?)\b',
);
final _budgetDelta = RegExp(
  r'^(?:(?:eh|kalau|kalo|misal|misalnya|gimana\s+kalau|gimana\s+kalo|bagaimana\s+kalau)\s+)*(?:(?:budgetnya|budgetku|anggarannya|anggaranku|uangku|uangnya|danaku|dananya|duitku|duitnya|dompetku|dompetnya|batasnya|budget|anggaran|uang|dana|duit)\s*(?:(?:jadi|menjadi|ke|naik(?:\s+jadi|\s+ke)?|turun(?:\s+jadi|\s+ke)?|berubah\s+(?:jadi|ke)|tinggal|cuma)\s*)?|(?:ubah|naikkan|naikin|turunkan|kurangi|ganti)\s+(?:batasnya|budgetnya|budgetku|anggarannya|uangku|dananya)?\s*(?:jadi|menjadi|ke)?\s*|jangan\s+lewat\s+)(\d+(?:[.,]\d+)?)\s*(ribu|rb|k|rupiah)?\s*(?:paling banyak|maksimal|aja|saja|deh|ya|dong|gimana|bagaimana)?[.!?]?$',
  caseSensitive: false,
);

AiInputAnalysis effectiveAnalysis(
  AiInputAnalysis original, {
  int? minPrice,
  int? budget,
  bool? strictMaxBudget,
  AiAvailabilityMode? availabilityMode,
  bool? includeUnavailable,
  required bool safety,
}) {
  final effectiveAvailability =
      availabilityMode ??
      (includeUnavailable != null
          ? (includeUnavailable
                ? AiAvailabilityMode.includeUnavailable
                : AiAvailabilityMode.orderableOnly)
          : original.availabilityMode);
  return AiInputAnalysis(
    normalizedMessage: original.normalizedMessage,
    catalogQuery: original.catalogQuery,
    minPrice: minPrice,
    maxBudget: budget,
    strictMaxBudget: strictMaxBudget ?? original.strictMaxBudget,
    containsSensitiveData: original.containsSensitiveData,
    isTransactionAttempt: original.isTransactionAttempt,
    isAllergenOrNutritionQuery: safety,
    isGeneralCulinaryQuery: original.isGeneralCulinaryQuery,
    availabilityMode: effectiveAvailability,
    invalidBudget: original.invalidBudget,
    isBudgetRemovalIntent: original.isBudgetRemovalIntent,
  );
}

AiInputAnalysis contextualBudgetDelta(
  AiInputAnalysis raw,
  AiSemanticState? prior,
) {
  if (prior is! AiCatalogContext ||
      raw.containsSensitiveData ||
      raw.isTransactionAttempt ||
      raw.isAllergenOrNutritionQuery) {
    return raw;
  }
  final m = _budgetDelta.firstMatch(raw.normalizedMessage.trim());
  if (m == null) return raw;
  final suffix = m.group(2) ?? '';
  final parsed = AiInputGuard.analyze('maksimal ${m.group(1)} $suffix'.trim());
  if (parsed.invalidBudget || parsed.maxBudget == null) return raw;
  return AiInputAnalysis(
    normalizedMessage: raw.normalizedMessage,
    catalogQuery: raw.catalogQuery,
    minPrice: raw.minPrice,
    maxBudget: raw.maxBudget != null && raw.maxBudget! < parsed.maxBudget!
        ? raw.maxBudget
        : parsed.maxBudget,
    strictMaxBudget: false,
    containsSensitiveData: false,
    isTransactionAttempt: false,
    isAllergenOrNutritionQuery: false,
    isGeneralCulinaryQuery: false,
    availabilityMode: raw.availabilityMode,
  );
}

AiIntent _clarify(String text) =>
    AiIntent(AiIntentKind.clarify, clarification: text);

/// Context may never override current privacy, safety or transaction decisions.
AiResolvedTurn resolveAiContext(AiInputAnalysis raw, AiSemanticState? prior) {
  final intent = classifyAiIntent(raw);
  if (raw.containsSensitiveData ||
      raw.isTransactionAttempt ||
      raw.invalidBudget ||
      intent.kind == AiIntentKind.outOfDomain) {
    return AiResolvedTurn(raw, intent);
  }
  final text = raw.normalizedMessage.toLowerCase().trim();
  if (_topicReset.hasMatch(text)) {
    if (intent.removedPreferenceTraits.isNotEmpty) {
      return AiResolvedTurn(
        raw,
        _clarify(
          'Katalog belum mencatat detail atribut tersebut secara pasti untuk mengecualikannya. Sebutkan nama menu, kategori, atau pengecualian nama menu (misalnya "selain ...") yang diinginkan.',
        ),
      );
    }
    return AiResolvedTurn(raw, intent);
  }
  // C1: On Turn 1 (or when no prior catalog context exists), explicit soft-trait
  // removal phrasing like "gak usah pedas" has no prior trait to drop; fail
  // closed instead of silently swallowing the negation.
  if (prior is! AiCatalogContext && intent.removedPreferenceTraits.isNotEmpty) {
    return AiResolvedTurn(
      raw,
      _clarify(
        'Katalog belum mencatat detail atribut tersebut secara pasti untuk mengecualikannya. Sebutkan nama menu, kategori, atau pengecualian nama menu (misalnya "selain ...") yang diinginkan.',
      ),
    );
  }
  final ordinals = <int>{};
  for (final match in [
    ..._ordinal.allMatches(text),
    ..._wordOrdinal.allMatches(text),
  ]) {
    final n = _number(match.group(1)!);
    if (n != null) ordinals.add(n);
  }
  final subjective = RegExp(
    r'\b(cocok|pilih|pilihan terbaik|sarankan|menurutmu|bagus|mengenyangkan|praktis)\b',
  ).hasMatch(text);
  final selectionFromList =
      prior is AiCatalogContext &&
      subjective &&
      RegExp(
        r'\b(yang mana|dari (?:pilihan|daftar|menu) tadi)\b',
      ).hasMatch(text);
  final implicitRelative =
      prior is AiCatalogContext &&
      prior.presented > 0 &&
      _relative.hasMatch(text) &&
      _scopeCategory.firstMatch(text) == null &&
      intent.query?.stallName == null &&
      intent.query?.exactName == null;
  final implicitSafetyFollowup =
      prior is AiCatalogContext &&
      prior.presented > 0 &&
      (prior.safetyScope || raw.isAllergenOrNutritionQuery) &&
      _safetyFollowup.hasMatch(text) &&
      _scopeCategory.firstMatch(text) == null &&
      intent.query?.stallName == null &&
      intent.query?.exactName == null &&
      (intent.query?.keyword.isEmpty ?? true);
  final reference =
      ordinals.isNotEmpty ||
      _deictic.hasMatch(text) ||
      selectionFromList ||
      implicitRelative ||
      implicitSafetyFollowup;
  if (reference) {
    if (prior is! AiCatalogContext) {
      return AiResolvedTurn(
        raw,
        _clarify(
          'Pilihan menu mana yang kamu maksud? Sebutkan nama menu atau tampilkan daftar dahulu.',
        ),
      );
    }
    if (subjective &&
        (ordinals.length > 16 ||
            selectionFromList && ordinals.isEmpty && prior.presented > 16)) {
      return AiResolvedTurn(
        raw,
        _clarify('Pilih paling banyak 16 nomor menu untuk dibandingkan.'),
        prior: prior,
        retainAnchor: true,
      );
    }
    if (ordinals.isEmpty) {
      if ((selectionFromList || implicitRelative || implicitSafetyFollowup) &&
          prior.focus == null &&
          prior.presented <= 16) {
        ordinals.addAll(List.generate(prior.presented, (i) => i + 1));
      } else if (prior.focus != null) {
        ordinals.add(prior.focus!);
      } else if (prior.presented == 1) {
        ordinals.add(1);
      } else if ((implicitRelative || implicitSafetyFollowup) &&
          prior.presented > 0) {
        ordinals.addAll(
          List.generate(prior.presented.clamp(0, 16), (i) => i + 1),
        );
      }
    }
    if (ordinals.isEmpty || ordinals.any((i) => i < 1 || i > prior.presented)) {
      return AiResolvedTurn(
        raw,
        _clarify(
          'Sebutkan nomor pilihan yang sudah ditampilkan atau nama menu yang ingin dibandingkan.',
        ),
        prior: prior,
        retainAnchor: true,
      );
    }
    final safety =
        raw.isAllergenOrNutritionQuery ||
        prior.safetyScope ||
        _safetyFollowup.hasMatch(text);
    final explicitCategory = _scopeCategory.firstMatch(text)?.group(0);
    if (!safety &&
        ((explicitCategory != null &&
                explicitCategory != prior.filters.category) ||
            RegExp(
              r'\b(kecuali|selain|tanpa|jangan|bukan)\b',
            ).hasMatch(text))) {
      return AiResolvedTurn(
        raw,
        _clarify(
          'Apakah kamu ingin memakai pilihan sebelumnya atau mengganti kriteria menu?',
        ),
        prior: prior,
        retainAnchor: true,
      );
    }
    final analysis = effectiveAnalysis(
      raw,
      minPrice: raw.minPrice,
      budget: raw.maxBudget,
      availabilityMode: raw.availabilityMode,
      safety: safety,
    );
    final op = safety
        ? AiReferenceOperation.safety
        : _relative.hasMatch(text)
        ? AiReferenceOperation.cheaper
        : subjective
        ? AiReferenceOperation.recommendation
        : _comparison.hasMatch(text) || ordinals.length > 1
        ? AiReferenceOperation.compare
        : AiReferenceOperation.information;
    return AiResolvedTurn(
      analysis,
      intent,
      prior: prior,
      ordinals: ordinals.toList(),
      referenceOperation: op,
      retainAnchor: true,
    );
  }
  if (prior is AiCulinaryContext &&
      !_catalogTurn.hasMatch(text) &&
      raw.maxBudget == null &&
      raw.minPrice == null &&
      (_culinaryFollowup.hasMatch(text) ||
          (intent.kind == AiIntentKind.clarify &&
              (text.endsWith('?') ||
                  RegExp(
                    r'\b(?:apa|siapa|kapan|dimana|di mana|berapa|kok|gimana|bagaimana|kenapa|mengapa)\b|[a-z]{3,}nya\b',
                  ).hasMatch(text)))) &&
      (intent.kind == AiIntentKind.clarify ||
          RegExp(
            r'\b(asalnya|prosesnya|resepnya|fungsinya|perannya|membuatnya|bahannya|bumbunya)\b',
          ).hasMatch(text))) {
    return AiResolvedTurn(
      effectiveAnalysis(
        raw,
        minPrice: raw.minPrice,
        budget: raw.maxBudget,
        availabilityMode: raw.availabilityMode,
        safety: raw.isAllergenOrNutritionQuery || prior.safetyScope,
      ),
      const AiIntent(AiIntentKind.culinary),
      prior: prior,
      topicHint: prior.topicHint,
    );
  }
  if (prior is AiCulinaryContext &&
      _catalogTurn.hasMatch(text) &&
      (text.contains('ada') ||
          text.contains('dijual') ||
          text.contains('jual')) &&
      (intent.query?.keyword.isEmpty ?? true)) {
    final cleanTopic = normalizeCulinaryTopicHint(
      prior.topicHint,
    ).toLowerCase();
    final bridgeParts = cleanTopic.split(
      RegExp(r'\s+(?:dan|sama|vs|dengan)\s+'),
    );
    final bridgeKeyword = bridgeParts.first.trim();
    return AiResolvedTurn(
      raw,
      AiIntent(
        AiIntentKind.deterministic,
        query: AiCatalogQuery(
          keyword: bridgeKeyword,
          minPrice: raw.minPrice,
          maxPrice: raw.maxBudget,
          availabilityMode: raw.availabilityMode,
          limit: 24,
        ),
        hasExplicitEntity: bridgeKeyword.isNotEmpty,
      ),
      prior: prior,
    );
  }
  if (prior is AiCatalogContext && intent.kind != AiIntentKind.culinary) {
    final old = prior.filters;
    final effectiveIntent =
        intent.kind == AiIntentKind.clarify &&
            intent.clarification ==
                'Sebutkan nama menu atau preferensi makanan yang ingin kamu cari.'
        ? classifyAiIntent(raw, catalogOnly: true)
        : intent;
    final q = effectiveIntent.query;
    final categories = _scopeCategory
        .allMatches(text)
        .map((m) => m.group(0)!)
        .toList();
    final replacement =
        categories.length == 2 && RegExp(r'^bukan\s+[^,]+,\s*').hasMatch(text);
    final category = replacement
        ? categories.last
        : q?.category ?? (categories.length == 1 ? categories.first : null);
    if (categories.toSet().length > 1 && !replacement && q == null) {
      return AiResolvedTurn(raw, intent);
    }
    final budgetOnly =
        (raw.maxBudget != null || raw.minPrice != null) &&
        category == null &&
        q?.exactName == null &&
        q?.stallName == null &&
        (q?.excludeTerms.isEmpty ?? true) &&
        effectiveIntent.preferenceTraits.isEmpty &&
        effectiveIntent.removedPreferenceTraits.isEmpty &&
        !effectiveIntent.clearPreferences &&
        (_budgetDelta.hasMatch(text) ||
            q?.keyword.isEmpty == true ||
            _correction.hasMatch(text) &&
                q != null &&
                q.keyword
                    .split(' ')
                    .every(
                      (v) => const {
                        'ubah',
                        'ganti',
                        'naikkan',
                        'naikin',
                        'turunkan',
                        'kurangi',
                        'jadi',
                        'menjadi',
                        'misal',
                        'misalnya',
                        'budgetnya',
                        'budgetku',
                        'anggarannya',
                        'anggaranku',
                        'uangku',
                        'uangnya',
                        'danaku',
                        'dananya',
                        'duitku',
                        'duitnya',
                        'dompetku',
                        'batasnya',
                        'batas',
                        'sekarang',
                        'ya',
                        'deh',
                        'eh',
                        'lebih',
                        'maksimum',
                        'jangan',
                        'lewat',
                        'naik',
                        'turun',
                        'berubah',
                      }.contains(v),
                    ));
    final correction =
        (_correction.hasMatch(text) ||
            (RegExp(
                  r'^(?:kalau|kalo|gimana kalau|bagaimana kalau)\b',
                ).hasMatch(text) &&
                (q?.keyword.isEmpty ?? true))) &&
        category != null &&
        q?.exactName == null &&
        (q?.excludeTerms.isEmpty ?? true);
    final removeBudget =
        raw.isBudgetRemovalIntent ||
        RegExp(
          r'^(?:sekarang\s+)?(?:tanpa|hapus|hilangkan)\s+(?:batas\s+)?(?:budget|anggaran)(?:nya)?[.!?]?$',
        ).hasMatch(text);
    final rankOnly =
        category == null &&
        q?.exactName == null &&
        q?.stallName == null &&
        q?.extreme == true &&
        q!.keyword
            .split(' ')
            .every(
              (word) => const {
                '',
                'mana',
                'aja',
                'saja',
                'urut',
                'urutan',
                'paling',
                'hemat',
              }.contains(word),
            );
    final stallOnly =
        category == null &&
        q?.exactName == null &&
        q?.keyword.isEmpty == true &&
        q?.stallName != null &&
        _correction.hasMatch(text);
    final newKeyword = q?.keyword ?? '';
    final hasNewExclude = q != null && q.excludeTerms.isNotEmpty;
    final hasPreferenceMutation =
        effectiveIntent.preferenceTraits.isNotEmpty ||
        effectiveIntent.removedPreferenceTraits.isNotEmpty ||
        effectiveIntent.clearPreferences;
    final hasNewSubjectOrPref =
        newKeyword.isNotEmpty ||
        effectiveIntent.preferences.isNotEmpty ||
        hasPreferenceMutation ||
        hasNewExclude;
    final hasRefinementCue =
        _refinementCue.hasMatch(text) ||
        hasNewExclude ||
        effectiveIntent.removedPreferenceTraits.isNotEmpty ||
        effectiveIntent.clearPreferences;
    final startsFreshSearch =
        RegExp(r'^(?:cari|carikan|tampilkan|daftar|lihat)\b').hasMatch(text) &&
        !RegExp(
          r'^(?:cari|carikan|tampilkan|daftar|lihat)\s+yang\b',
        ).hasMatch(text);
    final hasNarrowPriorScope =
        old.stallName != null ||
        const {
          'minuman',
          'camilan',
          'makanan ringan',
          'makanan penutup',
        }.contains(old.category);
    final subjectRefinement =
        !budgetOnly &&
        !correction &&
        !rankOnly &&
        !removeBudget &&
        !stallOnly &&
        !startsFreshSearch &&
        effectiveIntent.kind != AiIntentKind.clarify &&
        q?.exactName == null &&
        q?.stallName == null &&
        (category == null || category == old.category) &&
        hasNewSubjectOrPref &&
        (hasRefinementCue ||
            (!hasNarrowPriorScope && text.split(RegExp(r'\s+')).length <= 4));
    // C1: Only allow soft-trait removal ("gak usah yang berkuah", "bukan yang krispi")
    // when EVERY targeted trait was actually active in prior.preferenceTraits;
    // otherwise fail closed rather than silently swallowing an unverified negation.
    if (effectiveIntent.removedPreferenceTraits.isNotEmpty &&
        effectiveIntent.removedPreferenceTraits.any(
          (t) => !prior.preferenceTraits.contains(t),
        )) {
      return AiResolvedTurn(
        raw,
        _clarify(
          'Katalog belum mencatat detail atribut tersebut secara pasti untuk mengecualikannya. Sebutkan nama menu, kategori, atau pengecualian nama menu (misalnya "selain ...") yang diinginkan.',
        ),
        prior: prior,
      );
    }
    if (budgetOnly ||
        correction ||
        rankOnly ||
        removeBudget ||
        stallOnly ||
        subjectRefinement) {
      // C1: For leading category replacement ("Bukan makanan, minuman ..."),
      // re-run full classifyAiIntent on the replacement tail so _ambiguousHard,
      // _excludeSelainKecuali, _excludeTanpaEs, negated-trait checks, and safety
      // rules ALL execute identically instead of bypassing intent guards!
      AiIntent? replacementTailIntent;
      AiInputAnalysis? replacementTailAnalysis;
      if (replacement && text.contains(',')) {
        final tailText = raw.normalizedMessage
            .substring(raw.normalizedMessage.indexOf(',') + 1)
            .trim();
        if (tailText.isNotEmpty) {
          replacementTailAnalysis = AiInputGuard.analyze(
            tailText,
            explicitMaxBudget: raw.maxBudget,
          );
          replacementTailIntent = classifyAiIntent(replacementTailAnalysis);
          if (replacementTailAnalysis.containsSensitiveData ||
              replacementTailAnalysis.isTransactionAttempt ||
              replacementTailAnalysis.invalidBudget ||
              replacementTailIntent.kind == AiIntentKind.outOfDomain ||
              replacementTailIntent.kind == AiIntentKind.clarify) {
            return AiResolvedTurn(
              replacementTailAnalysis,
              replacementTailIntent,
              prior: prior,
            );
          }
          if (replacementTailIntent.removedPreferenceTraits.isNotEmpty) {
            return AiResolvedTurn(
              replacementTailAnalysis,
              _clarify(
                'Katalog belum mencatat detail atribut tersebut secara pasti untuk mengecualikannya. Sebutkan nama menu, kategori, atau pengecualian nama menu (misalnya "selain ...") yang diinginkan.',
              ),
              prior: prior,
            );
          }
        }
      }
      var cap = removeBudget ? null : raw.maxBudget ?? old.maxPrice;
      var floor = removeBudget ? null : raw.minPrice ?? old.minPrice;
      if (floor != null && cap != null && floor > cap) {
        if (raw.minPrice != null && raw.maxBudget == null) {
          // Explicit new price floor above prior cap supersedes the old cap.
          cap = null;
        } else if (raw.maxBudget != null && raw.minPrice == null) {
          // Explicit new budget cap below prior floor supersedes the old floor.
          floor = null;
        } else {
          floor = raw.minPrice;
        }
      }
      final keepSubject = !correction && !subjectRefinement;
      final resolvedKeyword = replacementTailIntent != null
          ? (replacementTailIntent.query?.keyword ?? '')
          : subjectRefinement
          ? (newKeyword.isNotEmpty ? newKeyword : old.keyword)
          : keepSubject
          ? old.keyword
          : '';
      final turnTraits = replacementTailIntent != null
          ? replacementTailIntent.preferenceTraits
          : effectiveIntent.preferenceTraits;
      final turnPreferences = replacementTailIntent != null
          ? replacementTailIntent.preferences
          : effectiveIntent.preferences;
      final isCategorySwitch = correction && category != old.category;
      final mergedPreferences = isCategorySwitch
          ? {
              ...turnPreferences,
              if (turnTraits.isNotEmpty && !turnPreferences.contains('taste'))
                'taste',
            }.toList()
          : effectiveIntent.clearPreferences
          ? const <String>[]
          : subjectRefinement
          ? {...prior.preferences, ...turnPreferences}.toList()
          : prior.preferences;
      final mergedTraits = isCategorySwitch
          ? mergePreferenceTraits(const [], turnTraits, replaceAll: true)
          : effectiveIntent.clearPreferences
          ? const <String>[]
          : subjectRefinement
          ? mergePreferenceTraits(
              prior.preferenceTraits,
              turnTraits,
              removed: effectiveIntent.removedPreferenceTraits,
            )
          : prior.preferenceTraits;
      final mergedExcludes = replacement
          ? (replacementTailIntent?.query?.excludeTerms ?? const <String>[])
                .take(aiContextMaxExcludeTerms)
                .toList(growable: false)
          : {
              ...old.excludeTerms,
              if (q != null) ...q.excludeTerms,
            }.take(aiContextMaxExcludeTerms).toList(growable: false);
      final resolvedAvailability =
          raw.availabilityMode != AiAvailabilityMode.orderableOnly
          ? raw.availabilityMode
          : old.availabilityMode;
      final resolvedCategory = category ?? old.category;
      final resolvedExtreme =
          q?.extreme == true || (keepSubject && old.extreme);
      final resolvedExactName = keepSubject ? old.exactName : null;
      final safety =
          raw.isAllergenOrNutritionQuery ||
          (replacementTailAnalysis?.isAllergenOrNutritionQuery ?? false) ||
          ((keepSubject || subjectRefinement) && prior.safetyScope);
      final explicitDeterministicCommand =
          q?.extreme == true ||
          (RegExp(
                r'^(?:oke\s+|ok\s+)?(?:tampilkan|daftar|lihat)\b',
              ).hasMatch(text) &&
              turnPreferences.isEmpty &&
              turnTraits.isEmpty);
      final resolvedKind =
          safety ||
              (!rankOnly &&
                  !removeBudget &&
                  !explicitDeterministicCommand &&
                  (prior.mode == AiContextMode.recommendation ||
                      turnPreferences.isNotEmpty ||
                      mergedTraits.isNotEmpty ||
                      hasPreferenceMutation))
          ? AiIntentKind.recommendation
          : AiIntentKind.deterministic;
      final query = AiCatalogQuery(
        keyword: resolvedKeyword,
        category: resolvedCategory,
        stallName: stallOnly
            ? q!.stallName!.replaceFirst(RegExp(r'\s+(aja|saja)$'), '')
            : replacementTailIntent?.query?.stallName ??
                  ((keepSubject || subjectRefinement) ? old.stallName : null),
        exactName: resolvedExactName,
        minPrice: floor,
        maxPrice: cap,
        excludeTerms: mergedExcludes,
        alternativeKeywords:
            replacementTailIntent?.query?.alternativeKeywords ??
            q?.alternativeKeywords ??
            const [],
        sort: q?.extreme == true
            ? q!.sort
            : old.descending
            ? AiCatalogSort.priceDesc
            : AiCatalogSort.priceAsc,
        extreme: resolvedExtreme,
        availabilityMode: resolvedAvailability,
        diversityMode: resolveCatalogDiversityMode(
          kind: resolvedKind,
          extreme: resolvedExtreme,
          exactName: resolvedExactName,
          keyword: resolvedKeyword,
          alternativeKeywords:
              replacementTailIntent?.query?.alternativeKeywords ??
              q?.alternativeKeywords ??
              const [],
          category: resolvedCategory,
          availabilityMode: resolvedAvailability,
        ),
        limit:
            effectiveIntent.requestedCount?.clamp(1, 50) ??
            (q?.extreme == true
                ? q!.limit
                : old.requestedCount ?? (old.extreme ? 1 : 24)),
      );
      return AiResolvedTurn(
        effectiveAnalysis(
          raw,
          minPrice: floor,
          budget: cap,
          availabilityMode: resolvedAvailability,
          safety: safety,
        ),
        AiIntent(
          resolvedKind,
          query: query,
          preferences: mergedPreferences,
          preferenceTraits: mergedTraits,
          removedPreferenceTraits: effectiveIntent.removedPreferenceTraits,
          clearPreferences: effectiveIntent.clearPreferences,
          hasExplicitEntity:
              (replacementTailIntent?.hasExplicitEntity ?? false) ||
              effectiveIntent.hasExplicitEntity ||
              (old.keyword.isNotEmpty && resolvedKeyword == old.keyword),
          requestedCount: effectiveIntent.requestedCount ?? old.requestedCount,
        ),
        prior: prior,
        mergedWithPrior: true,
      );
    }
    return AiResolvedTurn(raw, intent, prior: prior);
  }
  return AiResolvedTurn(raw, intent, prior: prior);
}
