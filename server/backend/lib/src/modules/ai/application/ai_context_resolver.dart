import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_input_guard.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_intent_parser.dart';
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
  });
  final AiInputAnalysis analysis;
  final AiIntent intent;
  final AiSemanticState? prior;
  final List<int> ordinals;
  final AiReferenceOperation? referenceOperation;
  final String? topicHint;
  final bool retainAnchor;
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
  r'\b(yang (?:tadi|itu|ini|sama)|menu (?:tadi|itu|ini)|dari itu|pilihan tadi)\b',
);
final _relative = RegExp(r'\b(lebih murah|lebih hemat)\b');
final _comparison = RegExp(r'\b(bandingkan|banding|bedanya|beda)\b');
final _correction = RegExp(
  r'\b(ubah|ganti|koreksi|bukan|naikkan|naikin|turunkan|kurangi|sekarang|saja|aja|budgetnya|anggarannya)\b',
);
final _scopeCategory = RegExp(
  r'\b(makanan utama|makanan berat|makanan ringan|makanan penutup|camilan|minuman|makanan)\b',
);
final _culinaryFollowup = RegExp(
  r'\b(asalnya|bedanya|kenapa|mengapa|bagaimana|gimana|prosesnya|resepnya|cara membuatnya|fungsinya|perannya)\b',
);
final _catalogTurn = RegExp(
  r'\b(kantin|katalog|menu|harga|tersedia|stok|termurah|termahal|paling murah)\b',
);
final _safetyFollowup = RegExp(
  r'\b(aman|alergi|alergen|halal|sertifikasi|kandungan|gizi|nutrisi)\b',
);
final _budgetDelta = RegExp(
  r'^(?:eh\s+)?(?:(?:budgetnya|anggarannya|batasnya|budget|anggaran)\s*|(?:ubah|naikkan|naikin|turunkan|kurangi|ganti)\s+(?:batasnya|budgetnya|anggarannya)?\s*(?:jadi|menjadi|ke)?\s*|jangan\s+lewat\s+)?(\d+(?:[.,]\d+)?)\s*(ribu|rb|k)\s*(?:paling banyak|maksimal|aja|deh|ya)?[.!?]?$',
  caseSensitive: false,
);
AiInputAnalysis effectiveAnalysis(
  AiInputAnalysis original, {
  int? budget,
  required bool includeUnavailable,
  required bool safety,
}) {
  return AiInputAnalysis(
    normalizedMessage: original.normalizedMessage,
    catalogQuery: original.catalogQuery,
    maxBudget: budget,
    containsSensitiveData: original.containsSensitiveData,
    isTransactionAttempt: original.isTransactionAttempt,
    isAllergenOrNutritionQuery: safety,
    isGeneralCulinaryQuery: original.isGeneralCulinaryQuery,
    includeUnavailable: includeUnavailable,
    invalidBudget: original.invalidBudget,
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
  final parsed = AiInputGuard.analyze('maksimal ${m.group(1)} ${m.group(2)}');
  if (parsed.invalidBudget || parsed.maxBudget == null) return raw;
  return AiInputAnalysis(
    normalizedMessage: raw.normalizedMessage,
    catalogQuery: raw.catalogQuery,
    maxBudget: raw.maxBudget != null && raw.maxBudget! < parsed.maxBudget!
        ? raw.maxBudget
        : parsed.maxBudget,
    containsSensitiveData: false,
    isTransactionAttempt: false,
    isAllergenOrNutritionQuery: false,
    isGeneralCulinaryQuery: false,
    includeUnavailable: raw.includeUnavailable,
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
  final reference =
      ordinals.isNotEmpty || _deictic.hasMatch(text) || selectionFromList;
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
      if (selectionFromList && prior.presented <= 16) {
        ordinals.addAll(List.generate(prior.presented, (i) => i + 1));
      } else if (prior.focus != null) {
        ordinals.add(prior.focus!);
      } else if (prior.presented == 1) {
        ordinals.add(1);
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
      budget: raw.maxBudget,
      includeUnavailable: raw.includeUnavailable,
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
      _culinaryFollowup.hasMatch(text) &&
      !_catalogTurn.hasMatch(text) &&
      (intent.kind == AiIntentKind.clarify ||
          RegExp(
            r'\b(asalnya|prosesnya|resepnya|fungsinya|perannya|membuatnya)\b',
          ).hasMatch(text))) {
    return AiResolvedTurn(
      effectiveAnalysis(
        raw,
        budget: raw.maxBudget,
        includeUnavailable: raw.includeUnavailable,
        safety: raw.isAllergenOrNutritionQuery || prior.safetyScope,
      ),
      const AiIntent(AiIntentKind.culinary),
      prior: prior,
      topicHint: prior.topicHint,
    );
  }
  if (prior is AiCulinaryContext &&
      _catalogTurn.hasMatch(text) &&
      (text.contains('ada') || text.contains('dijual')) &&
      (intent.query?.keyword.isEmpty ?? true)) {
    return AiResolvedTurn(
      raw,
      AiIntent(
        AiIntentKind.deterministic,
        query: AiCatalogQuery(
          keyword: prior.topicHint.toLowerCase(),
          maxPrice: raw.maxBudget,
          includeUnavailable: raw.includeUnavailable,
          limit: 24,
        ),
      ),
    );
  }
  if (prior is AiCatalogContext && intent.kind != AiIntentKind.culinary) {
    final old = prior.filters, q = intent.query;
    final categories = _scopeCategory
        .allMatches(text)
        .map((m) => m.group(0)!)
        .toList();
    final replacement =
        categories.length == 2 && RegExp(r'^bukan\s+[^,]+,\s*').hasMatch(text);
    final category = categories.isEmpty
        ? null
        : replacement
        ? categories.last
        : categories.first;
    if (categories.toSet().length > 1 && !replacement) {
      return AiResolvedTurn(raw, intent);
    }
    final budgetOnly =
        raw.maxBudget != null &&
        category == null &&
        q?.exactName == null &&
        q?.stallName == null &&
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
                        'budgetnya',
                        'anggarannya',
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
                      }.contains(v),
                    ));
    final correction =
        _correction.hasMatch(text) && category != null && q?.exactName == null;
    final removeBudget = RegExp(
      r'^(?:sekarang\s+)?(?:tanpa|hapus|hilangkan)\s+(?:batas\s+)?(?:budget|anggaran)(?:nya)?[.!?]?$',
    ).hasMatch(text);
    // A rank or narrowing request with no new subject operates on the active
    // topic. A complete named/category request remains a new intent.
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
    if (budgetOnly || correction || rankOnly || removeBudget || stallOnly) {
      final cap = removeBudget ? null : raw.maxBudget ?? old.maxPrice;
      final keepSubject = !correction;
      final query = AiCatalogQuery(
        keyword: keepSubject ? old.keyword : '',
        category: category ?? old.category,
        stallName: stallOnly
            ? q!.stallName!.replaceFirst(RegExp(r'\s+(aja|saja)$'), '')
            : keepSubject
            ? old.stallName
            : null,
        exactName: keepSubject ? old.exactName : null,
        maxPrice: cap,
        sort: q?.extreme == true
            ? q!.sort
            : old.descending
            ? AiCatalogSort.priceDesc
            : AiCatalogSort.priceAsc,
        extreme: q?.extreme == true || old.extreme,
        includeUnavailable: raw.includeUnavailable,
        limit:
            intent.requestedCount?.clamp(1, 50) ??
            (q?.extreme == true
                ? q!.limit
                : old.requestedCount ?? (old.extreme ? 1 : 24)),
      );
      final safety =
          raw.isAllergenOrNutritionQuery || (keepSubject && prior.safetyScope);
      return AiResolvedTurn(
        effectiveAnalysis(
          raw,
          budget: cap,
          includeUnavailable: raw.includeUnavailable,
          safety: safety,
        ),
        AiIntent(
          safety || (!rankOnly && prior.mode == AiContextMode.recommendation)
              ? AiIntentKind.recommendation
              : AiIntentKind.deterministic,
          query: query,
          preferences: prior.preferences,
          requestedCount: intent.requestedCount ?? old.requestedCount,
        ),
        prior: prior,
      );
    }
  }
  return AiResolvedTurn(raw, intent);
}
