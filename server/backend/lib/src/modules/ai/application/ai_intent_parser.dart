import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_input_guard.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_text_normalizer.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_catalog_query.dart';

enum AiIntentKind {
  deterministic,
  recommendation,
  culinary,
  outOfDomain,
  clarify,
  sensitive,
  transaction,
}

/// A bounded local parse. Unknown preferences are never interpreted as evidence
/// that a menu satisfies them. The original prompt is retained for the provider.
class AiIntent {
  const AiIntent(
    this.kind, {
    this.query,
    this.preferences = const [],
    this.preferenceTraits = const [],
    this.removedPreferenceTraits = const [],
    this.clearPreferences = false,
    this.isOpenRecommendation = false,
    this.hasExplicitEntity = false,
    this.requestedCount,
    this.clarification,
  });
  final AiIntentKind kind;
  final AiCatalogQuery? query;
  final List<String> preferences;
  final List<String> preferenceTraits;
  final List<String> removedPreferenceTraits;
  final bool clearPreferences;
  final bool isOpenRecommendation;
  final bool hasExplicitEntity;
  final int? requestedCount;
  final String? clarification;
}

final _category = RegExp(
  r'\b(makanan utama|makanan berat|makanan ringan|makanan penutup|camilan|makanan|minuman)\b',
);
final _highest = RegExp(r'\b(termahal|paling mahal|harga tertinggi)\b');
final _lowest = RegExp(r'\b(termurah|paling murah|harga terendah)\b');
final _count = RegExp(
  r'\b(\d{1,5})\s+(?:pilihan\s+)?(?:menu|makanan|minuman|camilan|rekomendasi)\b',
);
final _recommendation = RegExp(
  r'\b(rekomendasi(?:kan)?|sarankan|saran|pilihan|pilihkan|cocok|cocoknya|menurut|favorit|butuh|ingin|pengen|enaknya|mending|bagusnya|ada\s+ide|kira-kira|(?:makan|minum|beli|jajan)\s+apa)\b',
);
final _catalogAnchor = RegExp(
  r'^(?:apakah\s+)?ada\b|\b(menu|kantin|katalog|makanan|minuman|camilan|harga|pesan|cari|carikan|tampilkan|daftar|lihat|tersedia|stok)\b',
);
final _knowledge = RegExp(
  r'^(?:(?:eh|oh\s+iya|ngomong-ngomong|omong-omong|btw|sekalian\s+tanya|mau\s+tanya)[,\s]+)*(?:apa (?:itu|beda(?:nya)?|perbedaan|arti)|apakah (?:perbedaan|\S+\s+(?:mengandung|terbuat|berasal|termasuk|sama))|beda(?:nya)?|(?:dari mana|darimana) asal|mengapa|kenapa|jelaskan|bagaimana|gimana\s+(?:cara\s+)?(?:bikin|buat|masak))\b',
);
final _culinaryAnchor = RegExp(
  r'\b(makanan|minuman|kuliner|masakan|masak|memasak|resep|bumbu|nasi|rendang|pempek|ayam|soto|mie|mi|bakso|sayur|buah|kopi|teh|roti|telur|daging|ikan|sambal|fermentasi|adonan|gizi|nutrisi|alergen|alergi|gluten|halal)\b',
);
final _foreignTopic = RegExp(
  r'\b(kriptografi|enkripsi|dekripsi|cipher|algoritma|pemrograman|javascript|python|flutter|source code|kode program|matematika|persamaan|integral|turunan fungsi|politik|pemilu|presiden|saham|bitcoin|malware|jaringan komputer|cryptography|programming|election|politik)\b',
);
final _foreignAction = RegExp(
  r'\b(tulis(?:kan)? kode|buat(?:kan)? (?:kode|program|script|skrip)|debug kode|hitung(?:kan)? integral|write code|write a program)\b',
);

final _preferenceSlots = <String, RegExp>{
  'meal_context': RegExp(
    r'\b(?:makan\s+(?:siang|malam|pagi)|sarapan|bekal|buka puasa|sahur|makan sore)\b',
  ),
  'value': RegExp(
    r'\b(?:hemat|murah|ekonomis|terjangkau|ramah di kantong|tidak mahal|akhir bulan|(?:budget|anggaran|kantong)\s+(?:mahasiswa|pelajar|anak\s+kos|tipis|terbatas|hemat|pas-?pasan)|uang\s+(?:pas-?pasan|terbatas|tipis)|dana\s+(?:terbatas|tipis)|tanggal\s+tua)\b',
  ),
  'convenience': RegExp(
    r'\b(?:cepat saji|praktis|tidak lama|cepat|buru buru|buru-buru|waktu singkat|bisa dibawa pulang|dibawa pulang)\b',
  ),
  'satiety': RegExp(
    r'\b(?:mengenyangkan|kenyang|lapar|porsi besar|tidak mudah lapar)\b',
  ),
  'taste': RegExp(
    r'\b(?:pedas|manis|gurih|segar|enak|ringan|renyah|krispi|crispy|garing|tidak pedas|hangat|panas|dingin|adem|berkuah|kuah|kering|gorengan|digoreng|dibakar|rebusan|direbus|kukusan|dikukus)\b',
  ),
  'subjective': RegExp(
    r'\b(?:cocok|cocoknya|sehat|favorit|menurutmu|menurut|bandingkan|terbaik|enaknya|mending|bagusnya)\b',
  ),
};

// Safe catalog exclusions (item/category name exclusion, including conjoined
// lists like "selain siomay dan bakso", plus ice-free beverage modifier).
// Ingredient-absence phrases like "tanpa ayam" remain in _ambiguousHard and
// MUST fail closed to clarify/food-safety.
final _excludeSelainKecuali = RegExp(
  r'\b(?:selain|kecuali)\s+([a-z0-9]+(?:\s+[a-z0-9]+){0,2}?(?:\s+(?:dan|sama)\s+[a-z0-9]+(?:\s+[a-z0-9]+){0,2}?){0,3})(?=\s+(?:ada|apa|yang|di|maks|maksimal|max|budget|anggaran|rp|dengan|untuk|kantin|menu|makanan|minuman|camilan|rekomendasi|dong|ya|aja|saja|lagi|atau)\b|\s*[?!.,]|$)',
);
final _excludeBukan = RegExp(
  r'\bbukan\s+((?:makanan utama|makanan berat|makanan ringan|makanan penutup|camilan|makanan|minuman|[a-z0-9]+(?:\s+[a-z0-9]+){0,1}?)(?:\s+(?:dan|sama)\s+(?:makanan utama|makanan berat|makanan ringan|makanan penutup|camilan|makanan|minuman|[a-z0-9]+(?:\s+[a-z0-9]+){0,1}?)){0,3})(?=\s+(?:ada|apa|yang|di|maks|maksimal|max|budget|anggaran|rp|dengan|untuk|kantin|menu|makanan|minuman|camilan|rekomendasi|dong|ya|aja|saja|lagi|atau)\b|\s*[?!.,]|$)',
);
final _excludeTanpaEs = RegExp(r'\btanpa\s+es\b');

final _ambiguousHard = RegExp(
  r'\b(?:kecuali|selain|tanpa|jangan|antara|setidaknya|minimal|di atas|lebih dari|atau|bukan)\b',
);
final _explicitName = RegExp(
  r'''["“]([^"”]+)["”]|(?:bernama\s+|nama\s+menu\s+)(.+?)(?=\s+(?:di\s+|yang\s+|tidak tersedia|tersedia|habis|tutup)|$)''',
);
final _stall = RegExp(
  r'\bdi\s+(.+?)(?=\s+(?:untuk|dengan|yang|pada|maks|maksimal|max|budget|anggaran|rp|ada|jual|dijual|bisa|boleh|gak|ga|nggak|dong|ya|nih|deh|aja|saja|habis|tutup|tersedia|apa|berapa|mana|siapa|kapan|gimana|bagaimana|sih|kah|kok|selain|kecuali|bukan)\b|[?!.,]|$)',
);
const _nonStallLocatives = <String>{
  'kantin',
  'kantin cerdas',
  'kantin ini',
  'kantin kampus',
  'katalog',
  'kampus',
  'sini',
  'situ',
  'sana',
  'dekat sini',
  'sekitar sini',
  'tempat ini',
  'menu ini',
  'daftar ini',
  'pagi',
  'siang',
  'sore',
  'malam',
  'pagi hari',
  'siang hari',
  'sore hari',
  'malam hari',
  'waktu istirahat',
  'jam istirahat',
  'jam makan siang',
  'saat hujan',
  'musim hujan',
  'cuaca panas',
  'rumah',
  'kos',
  'kosan',
  'kelas',
  'jalan',
  'kantong',
  'perut',
};
final _filler = discourseFillerPattern;

AiDiversityMode resolveCatalogDiversityMode({
  required AiIntentKind kind,
  required bool extreme,
  required String? exactName,
  required String keyword,
  required List<String> alternativeKeywords,
  required String? category,
  required AiAvailabilityMode availabilityMode,
  bool explicitRecommendation = true,
}) {
  if (extreme ||
      kind == AiIntentKind.deterministic ||
      !explicitRecommendation ||
      exactName != null ||
      availabilityMode == AiAvailabilityMode.unavailableOnly ||
      keyword.isNotEmpty ||
      alternativeKeywords.isNotEmpty) {
    return AiDiversityMode.none;
  }
  if (category == 'makanan') return AiDiversityMode.foodBroad;
  if (category != null) return AiDiversityMode.categorySpread;
  return AiDiversityMode.catalogBroad;
}

AiIntent classifyAiIntent(
  AiInputAnalysis analysis, {
  bool catalogOnly = false,
}) {
  final rawLower = analysis.normalizedMessage
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final namedRaw = _explicitName.firstMatch(rawLower);
  final literalRaw = namedRaw?.group(1) ?? namedRaw?.group(2);
  final lower = literalRaw != null
      ? rawLower
      : normalizeIndonesianForParsing(rawLower);
  if (analysis.containsSensitiveData) {
    return const AiIntent(AiIntentKind.sensitive);
  }
  if (analysis.isTransactionAttempt) {
    return const AiIntent(AiIntentKind.transaction);
  }
  if (analysis.invalidBudget) {
    return const AiIntent(
      AiIntentKind.clarify,
      clarification:
          'Berapa batas anggaran dalam rupiah? Contoh: maksimal Rp15.000.',
    );
  }
  final foodContext =
      _culinaryAnchor.hasMatch(lower) || analysis.isAllergenOrNutritionQuery;
  if (_foreignAction.hasMatch(lower) ||
      (!foodContext &&
          (_foreignTopic.hasMatch(lower) ||
              RegExp(
                r'^\s*(?:(?:hitung|berapa|hasil dari)\s+)?\d+\s*[+*/=^-]\s*\d+\s*[?=]?\s*$',
              ).hasMatch(lower)))) {
    return const AiIntent(AiIntentKind.outOfDomain);
  }
  final explicitCatalogContext =
      analysis.maxBudget != null ||
      analysis.minPrice != null ||
      RegExp(
        r'\b(kantin|katalog|stok|tersedia|harga|termahal|termurah|paling mahal|paling murah)\b',
      ).hasMatch(lower);
  if (!catalogOnly &&
      (analysis.isGeneralCulinaryQuery ||
          (_knowledge.hasMatch(lower) &&
              foodContext &&
              !explicitCatalogContext))) {
    if (_knowledge.hasMatch(lower) &&
        !foodContext &&
        !_catalogAnchor.hasMatch(lower)) {
      return const AiIntent(
        AiIntentKind.clarify,
        clarification:
            'Apakah yang ingin kamu ketahui tentang makanan, minuman, atau menu kantin?',
      );
    }
    return const AiIntent(AiIntentKind.culinary);
  }
  if (lower.isEmpty && !catalogOnly) {
    return const AiIntent(
      AiIntentKind.clarify,
      clarification:
          'Mau mencari menu, rekomendasi sesuai anggaran, atau bertanya tentang kuliner?',
    );
  }

  final highest = _highest.hasMatch(lower);
  final lowest = _lowest.hasMatch(lower);
  if ((highest || lowest) &&
      RegExp(r'\b(resep|cara membuat|cara masak)\b').hasMatch(lower)) {
    return const AiIntent(
      AiIntentKind.clarify,
      clarification: 'Ingin resep atau mencari harga menu di kantin?',
    );
  }
  var remaining = AiInputGuard.withoutBudget(lower);
  remaining = remaining.replaceAll(_highest, ' ').replaceAll(_lowest, ' ');
  final count = int.tryParse(_count.firstMatch(remaining)?.group(1) ?? '');
  remaining = remaining.replaceAllMapped(
    _count,
    (m) => m.group(0)!.replaceFirst(RegExp(r'^\d+\s+(?:pilihan\s+)?'), ''),
  );
  if (highest && lowest || count == 0) {
    return const AiIntent(
      AiIntentKind.clarify,
      clarification:
          'Pilih rentang harga atau jumlah menu yang ingin ditampilkan.',
    );
  }
  final named = _explicitName.firstMatch(remaining);
  final literal = named?.group(1) ?? named?.group(2);
  if (named != null) {
    remaining = remaining.replaceRange(named.start, named.end, ' ');
  }
  final idiom = RegExp(r'\bramah di kantong\b');
  remaining = remaining.replaceAll(idiom, ' hemat ');
  final stallMatch = _stall.firstMatch(remaining);
  final rawStall = stallMatch
      ?.group(1)
      ?.trim()
      .replaceAll(RegExp(r'[?!.,]+$'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final stallName =
      rawStall == null ||
          rawStall.isEmpty ||
          _nonStallLocatives.contains(rawStall)
      ? null
      : rawStall;
  if (stallMatch != null &&
      (stallName != null || _nonStallLocatives.contains(rawStall))) {
    remaining = remaining.replaceRange(stallMatch.start, stallMatch.end, ' ');
  }
  if (literal == null && !analysis.isAllergenOrNutritionQuery) {
    remaining = stripSituationalClauses(
      remaining,
      includeUnavailable: analysis.includeUnavailable,
    );
  }

  // Extract soft-preference removal/clear cues BEFORE exclusion & ambiguity
  // guards. Requires explicit conversational drop phrasing ("gak usah yang ...",
  // "bukan yang ...") so catalog exclusions ("bukan gorengan") stay in _excludeBukan.
  var removedPreferenceTraits = const <String>[];
  var clearPreferences = false;
  if (literal == null &&
      !highest &&
      !lowest &&
      !analysis.isAllergenOrNutritionQuery) {
    final removed = extractRemovedPreferenceTraits(remaining);
    removedPreferenceTraits = removed.removed;
    remaining = removed.remaining;
    // Fail closed on any remaining negated/avoided attribute (e.g. "tidak dingin",
    // "gak manis", "tidak berkuah", "tidak digoreng", "tidak terlalu pedas",
    // "pantang pedas", "hindari pedas", "bukan pedas", "gak mau manis") so it
    // NEVER inverts into a positive soft trait or gets silently swallowed!
    if (hasUnrepresentableNegatedTrait(remaining)) {
      return const AiIntent(
        AiIntentKind.clarify,
        clarification:
            'Katalog belum mencatat detail atribut tersebut secara pasti untuk mengecualikannya. Sebutkan nama menu, kategori, atau pengecualian nama menu (misalnya "selain ...") yang diinginkan.',
      );
    }
    if (isPreferenceClearIntent(remaining)) {
      clearPreferences = true;
      remaining = remaining.replaceAll(
        RegExp(
          r'\b(?:tanpa\s+preferensi|hapus\s+preferensi|bebas\s+apa\s+aja|apa\s+aja\s+deh|terserah\s+apa\s+aja)\b',
        ),
        ' , ',
      );
    }
  }

  // Extract safe catalog exclusions ("selain siomay", "bukan camilan", "tanpa es")
  // BEFORE category detection so excluded categories do not create false
  // multi-category ambiguity. Keep "tanpa <ingredient>" blocked below!
  final excludeTerms = <String>[];
  final isLeadingCategoryReplace = RegExp(
    r'^bukan\s+[^,]+,\s*',
  ).hasMatch(rawLower);
  if (literal == null && !analysis.isAllergenOrNutritionQuery) {
    void collectExclude(String? rawTerm) {
      if (rawTerm == null) return;
      for (final part in rawTerm.split(RegExp(r'\s+(?:dan|sama)\s+'))) {
        final cleaned = part
            .trim()
            .replaceAll(RegExp(r'[^a-z0-9\s-]'), ' ')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim()
            .replaceAll(RegExp(r'^-+|-+$'), '')
            .trim();
        if (cleaned.length >= 2 &&
            cleaned.length <= 60 &&
            !excludeTerms.contains(cleaned) &&
            excludeTerms.length < 6) {
          excludeTerms.add(cleaned);
        }
      }
    }

    remaining = remaining.replaceAllMapped(_excludeSelainKecuali, (m) {
      collectExclude(m.group(1));
      return ' , ';
    });
    if (!isLeadingCategoryReplace) {
      remaining = remaining.replaceAllMapped(_excludeBukan, (m) {
        collectExclude(m.group(1));
        return ' , ';
      });
    }
    if (_excludeTanpaEs.hasMatch(remaining)) {
      collectExclude('es');
      remaining = remaining.replaceAll(_excludeTanpaEs, ' , ');
    }
  }

  final categories = _category
      .allMatches(remaining)
      .map((m) => m.group(0)!)
      .toSet();
  String? category;
  if (categories.length > 1) {
    final isFoodAndDrinkCombo =
        !highest &&
        !lowest &&
        categories.contains('minuman') &&
        categories.any((c) => c != 'minuman') &&
        !isLeadingCategoryReplace;
    if (isFoodAndDrinkCombo) {
      category = null;
    } else {
      return const AiIntent(
        AiIntentKind.clarify,
        clarification: 'Pilih satu kategori menu yang ingin dicari.',
      );
    }
  } else {
    category = categories.isEmpty ? null : categories.single;
  }
  remaining = remaining.replaceAll(_category, ' ');

  final preferenceTraits =
      (!highest &&
          !lowest &&
          literal == null &&
          !analysis.isAllergenOrNutritionQuery)
      ? extractPreferenceTraits(remaining)
      : const <String>[];
  final preferences = <String>[];
  if (!highest && !lowest) {
    for (final slot in _preferenceSlots.entries) {
      if (slot.value.hasMatch(remaining)) {
        preferences.add(slot.key);
        remaining = remaining.replaceAll(slot.value, ' , ');
      }
    }
  }
  if (category == null &&
      categories.length <= 1 &&
      (preferences.contains('meal_context') ||
          preferences.contains('satiety'))) {
    category = 'makanan';
  }
  if ((highest || lowest) &&
      _preferenceSlots.values.any((p) => p.hasMatch(remaining))) {
    return const AiIntent(
      AiIntentKind.clarify,
      clarification:
          'Pilih pencarian harga tertinggi/terendah atau rekomendasi berdasarkan preferensi.',
    );
  }

  // Handle natural "atau" alternatives:
  // 1) Dangling "atau" left after preference/category extraction ("pedas atau gurih")
  // 2) Two dish-name alternatives ("nasi goreng atau mie ayam")
  final alternativeKeywords = <String>[];
  if (literal == null &&
      !highest &&
      !lowest &&
      !analysis.isAllergenOrNutritionQuery &&
      RegExp(r'\batau\b').hasMatch(remaining) &&
      !RegExp(
        r'\b(kecuali|selain|tanpa|jangan|antara|setidaknya|minimal|di atas|lebih dari|bukan)\b',
      ).hasMatch(remaining)) {
    final segments = remaining.split(RegExp(r'\batau\b'));
    if (segments.length == 2) {
      final left = _cleanSubjectTokens(
        segments[0],
        stripAvailabilityWords: analysis.includeUnavailable,
      );
      final right = _cleanSubjectTokens(
        segments[1],
        stripAvailabilityWords: analysis.includeUnavailable,
      );
      if (left.isEmpty && right.isEmpty) {
        // Pure preference/category/availability disjunction ("pedas atau gurih",
        // "tutup atau habis") — remove dangling "atau".
        remaining = remaining.replaceAll(RegExp(r'\batau\b'), ' ');
      } else if (left.isNotEmpty &&
          right.isNotEmpty &&
          left.split(' ').length <= 3 &&
          right.split(' ').length <= 3) {
        alternativeKeywords.addAll([left, right]);
        remaining = '';
      }
    }
  }

  final hasHardAmbiguity = _ambiguousHard.hasMatch(remaining);
  if (hasHardAmbiguity &&
      !analysis.isAllergenOrNutritionQuery &&
      !(analysis.includeUnavailable &&
          !RegExp(
            r'\b(kecuali|selain|tanpa|jangan|antara|setidaknya|minimal|di atas|lebih dari|bukan)\b',
          ).hasMatch(remaining))) {
    return const AiIntent(
      AiIntentKind.clarify,
      clarification:
          'Bisa perjelas satu pilihan menu dan batas harga yang harus dipenuhi?',
    );
  }

  final rawKeyword =
      literal?.trim() ??
      (alternativeKeywords.isNotEmpty
          ? ''
          : analysis.isAllergenOrNutritionQuery
          ? _safetyCatalogKeyword(remaining)
          : _cleanSubjectTokens(
              remaining,
              stripAvailabilityWords: analysis.includeUnavailable,
            ));

  final resolvedSubject = _resolveSubjectOrOpenRecommendation(
    lower: lower,
    remaining: remaining,
    rawKeyword: rawKeyword,
    category: category,
    categories: categories,
    hasBudgetConstraint:
        analysis.maxBudget != null || analysis.minPrice != null,
    eligibleForOpenResolution:
        !catalogOnly &&
        literal == null &&
        alternativeKeywords.isEmpty &&
        !highest &&
        !lowest &&
        !analysis.isAllergenOrNutritionQuery,
  );
  final keyword = resolvedSubject.keyword;
  final isOpenRecommendation = resolvedSubject.isOpenRecommendation;
  category = resolvedSubject.category;

  if (keyword.length > 500 || (stallName?.length ?? 0) > 120) {
    return const AiIntent(
      AiIntentKind.clarify,
      clarification:
          'Persingkat nama menu atau kantin agar pencarian dapat dipastikan.',
    );
  }
  if (!catalogOnly &&
      category == null &&
      literal == null &&
      keyword.isEmpty &&
      alternativeKeywords.isEmpty &&
      !analysis.isAllergenOrNutritionQuery &&
      preferences.contains('convenience') &&
      RegExp(r'\bcepat saji\b').hasMatch(lower)) {
    category = 'makanan';
  }
  final structured =
      literal != null ||
      RegExp(
        r'^(?:tampilkan|daftar|lihat|(?:apakah\s+)?ada)\b',
      ).hasMatch(lower) ||
      highest ||
      lowest ||
      analysis.maxBudget != null ||
      analysis.minPrice != null ||
      analysis.includeUnavailable ||
      excludeTerms.isNotEmpty ||
      alternativeKeywords.isNotEmpty ||
      category != null ||
      stallName != null ||
      count != null;
  final hybrid =
      !catalogOnly &&
      (analysis.isAllergenOrNutritionQuery ||
          isOpenRecommendation ||
          preferences.isNotEmpty ||
          preferenceTraits.isNotEmpty ||
          removedPreferenceTraits.isNotEmpty ||
          clearPreferences ||
          alternativeKeywords.isNotEmpty ||
          (_recommendation.hasMatch(lower) &&
              !highest &&
              !lowest &&
              literal == null));
  if (!catalogOnly &&
      !structured &&
      !hybrid &&
      !_catalogAnchor.hasMatch(lower) &&
      !foodContext) {
    return const AiIntent(
      AiIntentKind.clarify,
      clarification:
          'Sebutkan nama menu atau preferensi makanan yang ingin kamu cari.',
    );
  }
  if ((highest || lowest) && analysis.isAllergenOrNutritionQuery) {
    return const AiIntent(
      AiIntentKind.clarify,
      clarification:
          'Pilih dulu pencarian harga atau tanyakan keamanan makanan kepada pemilik kantin. Informasi alergen belum terverifikasi.',
    );
  }
  final extreme = highest || lowest;
  final limit = (count ?? (extreme ? 1 : 24)).clamp(1, 50).toInt();
  final kind = hybrid || (!structured && !catalogOnly)
      ? AiIntentKind.recommendation
      : AiIntentKind.deterministic;
  final explicitRecSignal =
      isOpenRecommendation ||
      preferences.isNotEmpty ||
      preferenceTraits.isNotEmpty ||
      removedPreferenceTraits.isNotEmpty ||
      clearPreferences ||
      categories.length > 1 ||
      (_recommendation.hasMatch(lower) &&
          !highest &&
          !lowest &&
          literal == null);
  final diversityMode = resolveCatalogDiversityMode(
    kind: kind,
    extreme: extreme,
    exactName: literal?.trim(),
    keyword: keyword,
    alternativeKeywords: alternativeKeywords,
    category: category,
    availabilityMode: analysis.availabilityMode,
    explicitRecommendation: explicitRecSignal,
  );
  final query = AiCatalogQuery(
    keyword: keyword,
    category: category,
    stallName: stallName,
    minPrice: analysis.minPrice,
    maxPrice: analysis.maxBudget,
    excludeTerms: excludeTerms,
    alternativeKeywords: alternativeKeywords,
    exactName: literal?.trim(),
    sort: highest ? AiCatalogSort.priceDesc : AiCatalogSort.priceAsc,
    limit: limit,
    extreme: extreme,
    availabilityMode: analysis.availabilityMode,
    diversityMode: diversityMode,
  );
  return AiIntent(
    kind,
    query: query,
    preferences: preferences,
    preferenceTraits: preferenceTraits,
    removedPreferenceTraits: removedPreferenceTraits,
    clearPreferences: clearPreferences,
    isOpenRecommendation: isOpenRecommendation,
    hasExplicitEntity: literal != null || resolvedSubject.hasExplicitEntity,
    requestedCount: count,
  );
}

final _explicitEntityAfterRequestVerb = RegExp(
  r'\b(?:pengen|ingin|mau|cari|carikan|rekomendasi(?:kan)?|sarankan|saran|beli|ada|makan|minum)\s+(?:banget\s+|sekali\s+)?(?:makan\s+|minum\s+)?([a-z0-9]+(?:\s+[a-z0-9]+){0,3}?)(?=\s+(?:apa|apaan|ya|yah|nih|dong|sih|deh|aja|saja|gak|ga|nggak|tidak|habis|abis|setelah|sesudah|sebelum|buat|untuk|waktu|pas|saat|di|dari|sejak|maks|maksimal|max|budget|anggaran|uang|dana|duit|dompet|rp|selain|kecuali|bukan|yang|tapi|tetapi|namun|soalnya|karena|padahal|hari|ini|sekarang|tadi)\b|\s*[?!.,;]|$)',
);

final _preVerbalEntityPattern = RegExp(
  r'\b([a-z0-9]+(?:\s+[a-z0-9]+){0,2}?)\s+(?:ada\s+(?:gak|ga|nggak|tidak|kah|ya)\b|apa\s+yang\b)',
);

final _pastOrBoredMealClause = RegExp(
  r'^(?:(?:aku|saya|gue|gw)\s+)?(?:(?:tadi(?:\s+(?:pagi|siang|sore|malam))?|baru(?:\s+aja)?|barusan|sudah|udah|belum|habis|abis|(?:(?:lagi|sedang|agak|mulai)\s+)?(?:bosan|bosen)(?:\s+(?:banget|sekali))?)\s+){1,3}(?:makan|minum|sarapan)\b',
);

final _openInterrogativeSelection = RegExp(
  r'\b(?:(?:enaknya|mending|cocoknya|bagusnya|kira-kira|bingung(?:\s+mau)?|(?:gak|ga|nggak|tidak)\s+tahu(?:\s+mau)?)\s+(?:(?:mau|ingin|harus|bisa)\s+)?(?:makan|minum|beli|pilih|jajan|pesan)?\s*apa\b|(?:makan|minum|beli|jajan)\s+apa(?:\s+(?:ya|yah|nih|dong|sih|deh|enaknya|bagusnya|cocoknya|hari\s+ini))?\b)',
);

final _physiologicalMealState = RegExp(
  r'\b(?:belum\s+(?:makan|sarapan)|perut\b[^,.;!?]{0,24}\b(?:bunyi|keroncongan|kosong|lapar|keruyukan|minta\s+diisi)|lapar|keroncongan|haus|tenggorokan\s+kering|bosan\s+(?:sama\s+)?menu)\b',
);

const _nonEntityTargetWords = <String>{
  'apa',
  'apaan',
  'apapun',
  'apa-apa',
  'sesuatu',
  'ide',
  'menu',
  'makanan',
  'minuman',
  'camilan',
  'makan',
  'minum',
  'beli',
  'jajan',
  'pilih',
  'pilihan',
  'rekomendasi',
  'saran',
  'biasa',
  'sama',
  'itu',
  'ini',
  'lain',
  'lainnya',
  'baru',
  'aja',
  'saja',
  'dong',
  'deh',
  'nih',
  'ya',
  'yah',
  'sih',
  'banget',
  'sekali',
  'lagi',
  'tadi',
  'hari',
  'pagi',
  'siang',
  'sore',
  'malam',
  'seharian',
  'berat',
  'ringan',
  'terus',
  'bareng',
  'temen',
  'teman',
  'dulu',
  'juga',
  'cuma',
  'hanya',
  'tinggal',
  'jadi',
  'doang',
};

/// Separates explicit catalog dish entities from open conversational need
/// narratives across multi-clause Indonesian requests:
/// - Preserves explicit entities even inside open interrogatives ("enaknya makan ayam apa?"),
///   existence checks ("ada ramen gak?", "sushi ada gak?"), pre-verbal questions
///   ("nasi apa yang enak?"), or long situational narratives ("belum makan dari pagi..., pengen sushi salmon").
/// - Skips past/negative/boredom meal clauses ("belum makan seharian", "bosan makan nasi",
///   "tadi pagi udah makan ayam") so rejected or past meals are never captured as desired dishes.
/// - Clears narrative-only residue ONLY when zero concrete entity is targeted AND
///   a positive open-need signal is present.
({
  String keyword,
  String? category,
  bool isOpenRecommendation,
  bool hasExplicitEntity,
})
_resolveSubjectOrOpenRecommendation({
  required String lower,
  required String remaining,
  required String rawKeyword,
  required String? category,
  required Set<String> categories,
  required bool hasBudgetConstraint,
  required bool eligibleForOpenResolution,
}) {
  if (!eligibleForOpenResolution) {
    return (
      keyword: rawKeyword,
      category: category,
      isOpenRecommendation: false,
      hasExplicitEntity: false,
    );
  }

  final clauses = remaining
      .split(
        RegExp(r'[.!?;,\n]+|\b(?:tapi|tetapi|namun|soalnya|karena|padahal)\b'),
      )
      .map((c) => c.trim())
      .where((c) => c.isNotEmpty)
      .toList();

  // Check 1: Detect any concrete explicit dish entity attached to a request/existence verb,
  // skipping past/negative/boredom clauses ("belum makan...", "bosan makan nasi", "udah makan ayam").
  final explicitEntities = <String>[];
  void collectEntity(String? rawPhrase) {
    if (rawPhrase == null) return;
    final cleaned = _cleanSubjectTokens(rawPhrase);
    final tokens = cleaned
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 2 && !_nonEntityTargetWords.contains(t))
        .toList();
    if (tokens.isNotEmpty) {
      final phrase = tokens.join(' ');
      if (!explicitEntities.contains(phrase)) {
        explicitEntities.add(phrase);
      }
    }
  }

  for (final clause in clauses) {
    if (_pastOrBoredMealClause.hasMatch(clause)) continue;
    for (final m in _explicitEntityAfterRequestVerb.allMatches(clause)) {
      collectEntity(m.group(1));
    }
    for (final m in _preVerbalEntityPattern.allMatches(clause)) {
      collectEntity(m.group(1));
    }
  }

  final hasOpenInterrogative = _openInterrogativeSelection.hasMatch(lower);
  final hasPhysiologicalNeed =
      hasBudgetConstraint && _physiologicalMealState.hasMatch(lower);

  if (explicitEntities.isNotEmpty) {
    // Isolate ONLY the explicit dish target and NEVER override category with
    // narrative inferredCategory (e.g. "Belum makan dari pagi, beli jus alpukat"
    // must keep category=null, not force category='makanan'!).
    final isolatedEntity = explicitEntities.join(' ');
    return (
      keyword: isolatedEntity,
      category: category,
      isOpenRecommendation: false,
      hasExplicitEntity: true,
    );
  }

  // Infer broad category only for open entity-less recommendations when
  // unambiguous and not already specified.
  String? inferredCategory = category;
  if (inferredCategory == null && categories.length <= 1) {
    final asksFood = RegExp(
      r'\b(?:makan|belum\s+makan|belum\s+sarapan|perut|lapar|keroncongan)\b',
    ).hasMatch(lower);
    final asksDrink = RegExp(r'\b(?:minum|haus|tenggorokan)\b').hasMatch(lower);
    final asksSnack = RegExp(r'\b(?:jajan|ngemil)\b').hasMatch(lower);
    if (asksFood && !asksDrink) {
      inferredCategory = 'makanan';
    } else if (asksDrink && !asksFood) {
      inferredCategory = 'minuman';
    } else if (asksSnack && !asksFood && !asksDrink) {
      inferredCategory = 'camilan';
    }
  }

  // Check 2: Zero explicit dish entity + positive open-need structural signal.
  if (hasOpenInterrogative || hasPhysiologicalNeed) {
    return (
      keyword: '',
      category: inferredCategory,
      isOpenRecommendation: true,
      hasExplicitEntity: false,
    );
  }

  return (
    keyword: rawKeyword,
    category: category,
    isOpenRecommendation: false,
    hasExplicitEntity: false,
  );
}

String _cleanSubjectTokens(String raw, {bool stripAvailabilityWords = false}) {
  var cleaned = raw;
  if (stripAvailabilityWords) {
    cleaned = cleaned.replaceAll(
      RegExp(
        r'\b(?:habis|kosong|tutup|tidak\s+tersedia|nonaktif|termasuk|sekalian|sedang|lagi)\b',
      ),
      ' ',
    );
  }
  return cleaned
      .replaceAll(_filler, ' ')
      .replaceAll(RegExp(r'[^a-z0-9\s-]'), ' ')
      .split(RegExp(r'\s+'))
      .where((s) => s.isNotEmpty && s.length >= 2)
      .join(' ');
}

/// Existing internal helper retained for callers/tests. Clarifications stay local.
AiCatalogQuery? parseCatalogIntent(AiInputAnalysis analysis) {
  if (analysis.isAllergenOrNutritionQuery ||
      RegExp(
        r'\b(resep|cara membuat|cara masak)\b',
      ).hasMatch(analysis.normalizedMessage.toLowerCase())) {
    return null;
  }
  final intent = classifyAiIntent(analysis);
  if (intent.kind == AiIntentKind.deterministic) return intent.query;
  if (intent.kind == AiIntentKind.clarify && intent.clarification != null) {
    return AiCatalogQuery(keyword: '', clarification: intent.clarification);
  }
  return null;
}

String _safetyCatalogKeyword(String text) {
  final safety = RegExp(
    r'\b(?:aman|bebas|alergi(?:nya)?|alergen(?:nya)?|kandungan(?:nya)?|nutrisi(?:nya)?|gizi(?:nya)?|kalori(?:nya)?|protein(?:nya)?|tinggi\s+protein|halal|gluten|sertifikasi(?:nya)?|vegetarian|vegan|plant[- ]?based|maag|asam\s+lambung|diabetes|hipertensi|rendah\s+(?:gula|garam|lemak|kalori|kolesterol|natrium)|tanpa\s+(?:msg|micin|santan|gula|garam|minyak|pengawet|bawang|telur|susu|tepung)|(?:tidak|gak|ga|nggak|ngga|enggak)\s+boleh)\b',
  ).firstMatch(text);
  final product = safety == null ? text : text.substring(0, safety.start);
  return product
      .replaceAll(_filler, ' ')
      .replaceAll(RegExp(r'[^a-z0-9\s-]'), ' ')
      .split(RegExp(r'\s+'))
      .where((s) => s.length >= 2)
      .join(' ');
}
