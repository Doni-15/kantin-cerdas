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
    this.requestedCount,
    this.clarification,
  });
  final AiIntentKind kind;
  final AiCatalogQuery? query;
  final List<String> preferences;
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
  r'\b(rekomendasi(?:kan)?|sarankan|saran|pilihan|pilihkan|cocok|menurut|favorit|butuh|ingin|pengen|enaknya|ada\s+ide|kira-kira|(?:makan|minum)\s+apa)\b',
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
    r'\b(?:pedas|manis|gurih|segar|enak|ringan|renyah|tidak pedas|hangat|dingin|berkuah)\b',
  ),
  'subjective': RegExp(
    r'\b(?:cocok|sehat|favorit|menurutmu|menurut|bandingkan|terbaik|enaknya)\b',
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

  final preferences = <String>[];
  if (!highest && !lowest) {
    for (final slot in _preferenceSlots.entries) {
      if (slot.value.hasMatch(remaining)) {
        preferences.add(slot.key);
        remaining = remaining.replaceAll(slot.value, ' ');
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

  final keyword =
      literal?.trim() ??
      (alternativeKeywords.isNotEmpty
          ? ''
          : analysis.isAllergenOrNutritionQuery
          ? _safetyCatalogKeyword(remaining)
          : _cleanSubjectTokens(
              remaining,
              stripAvailabilityWords: analysis.includeUnavailable,
            ));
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
          preferences.isNotEmpty ||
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
      preferences.isNotEmpty ||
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
    requestedCount: count,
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
    r'\b(?:aman|bebas|alergi(?:nya)?|alergen(?:nya)?|kandungan(?:nya)?|nutrisi(?:nya)?|gizi(?:nya)?|kalori(?:nya)?|protein(?:nya)?|tinggi\s+protein|halal|gluten|sertifikasi(?:nya)?)\b',
  ).firstMatch(text);
  final product = safety == null ? text : text.substring(0, safety.start);
  return product
      .replaceAll(_filler, ' ')
      .replaceAll(RegExp(r'[^a-z0-9\s-]'), ' ')
      .split(RegExp(r'\s+'))
      .where((s) => s.length >= 2)
      .join(' ');
}
