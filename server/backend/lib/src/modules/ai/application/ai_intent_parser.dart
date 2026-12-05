import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_input_guard.dart';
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
  r'\b(rekomendasi(?:kan)?|sarankan|saran|pilihan|cocok|menurut|favorit)\b',
);
final _catalogAnchor = RegExp(
  r'\b(menu|kantin|katalog|makanan|minuman|camilan|harga|pesan|cari|carikan|tampilkan|tersedia|stok)\b',
);
final _knowledge = RegExp(
  r'^(?:apa (?:itu|beda(?:nya)?|perbedaan|arti)|apakah perbedaan|(?:dari mana|darimana) asal|mengapa|kenapa|jelaskan|bagaimana)\b',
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

// Closed semantic slots, not additions to stop words. Match multiword concepts
// before residual product names. Preferences are not hard predicates.
final _preferenceSlots = <String, RegExp>{
  'meal_context': RegExp(
    r'\b(?:makan\s+(?:siang|malam|pagi)|sarapan|bekal|buka puasa|sahur|makan sore)\b',
  ),
  'value': RegExp(
    r'\b(?:hemat|murah|ekonomis|terjangkau|ramah di kantong|tidak mahal)\b',
  ),
  'convenience': RegExp(
    r'\b(?:cepat saji|praktis|tidak lama|cepat|buru buru|buru-buru|waktu singkat|bisa dibawa pulang|dibawa pulang)\b',
  ),
  'satiety': RegExp(
    r'\b(?:mengenyangkan|kenyang|porsi besar|tidak mudah lapar)\b',
  ),
  'taste': RegExp(
    r'\b(?:pedas|manis|gurih|segar|enak|ringan|renyah|tidak pedas)\b',
  ),
  'subjective': RegExp(
    r'\b(?:cocok|sehat|favorit|menurutmu|menurut|bandingkan|terbaik)\b',
  ),
};
final _ambiguousHard = RegExp(
  r'\b(?:kecuali|selain|tanpa|jangan|antara|setidaknya|minimal|di atas|lebih dari|atau|bukan)\b',
);
final _explicitName = RegExp(
  r'''["“]([^"”]+)["”]|(?:bernama\s+|nama\s+menu\s+)(.+?)(?=\s+(?:di\s+|yang\s+|tidak tersedia|tersedia|habis|tutup)|$)''',
);
final _stall = RegExp(r'\bdi\s+(.+?)(?=\s+(?:untuk|dengan|yang|pada)\b|$)');
final _filler = RegExp(
  r'\b(ada|apa|apakah|cari|carikan|tolong|menu|makanan|minuman|camilan|makan|minum|yang|untuk|dengan|saya|aku|mau|ingin|beri|berikan|kasih|dong|nih|rekomendasi(?:kan)?|sarankan|saran|pilihan|berapa|harga|kantin|katalog|tampilkan|lihat|semua|status|tersedia|sekarang|hari ini|sedang|lagi|termasuk|tidak|habis|tutup|nonaktif|dan|atau|di|dari|bernama|nama)\b',
);

AiIntent classifyAiIntent(
  AiInputAnalysis analysis, {
  bool catalogOnly = false,
}) {
  final lower = analysis.normalizedMessage
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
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
      RegExp(
        r'\b(kantin|katalog|stok|tersedia|harga|termahal|termurah|paling mahal|paling murah)\b',
      ).hasMatch(lower);
  if (!catalogOnly &&
      (analysis.isGeneralCulinaryQuery ||
          (_knowledge.hasMatch(lower) &&
              foodContext &&
              !explicitCatalogContext))) {
    // Unknown subjects in bare knowledge questions need context, not a paid guess.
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
  // Capture explicit product names before semantic phrase removal.
  final named = _explicitName.firstMatch(remaining);
  final literal = named?.group(1) ?? named?.group(2);
  if (named != null) {
    remaining = remaining.replaceRange(named.start, named.end, ' ');
  }
  // Remove the idiom before interpreting a remaining "di ..." as a stall.
  final idiom = RegExp(r'\bramah di kantong\b');
  remaining = remaining.replaceAll(idiom, ' hemat ');
  final stallMatch = _stall.firstMatch(remaining);
  final rawStall = stallMatch
      ?.group(1)
      ?.trim()
      .replaceAll(RegExp(r'[?!.]+$'), '')
      .trim();
  final stallName =
      rawStall == null ||
          rawStall.isEmpty ||
          const {'kantin', 'kantin cerdas', 'katalog'}.contains(rawStall)
      ? null
      : rawStall;
  if (stallMatch != null) {
    remaining = remaining.replaceRange(stallMatch.start, stallMatch.end, ' ');
  }
  final categories = _category
      .allMatches(remaining)
      .map((m) => m.group(0)!)
      .toSet();
  if (categories.length > 1) {
    return const AiIntent(
      AiIntentKind.clarify,
      clarification: 'Pilih satu kategori menu yang ingin dicari.',
    );
  }
  String? category = categories.isEmpty ? null : categories.single;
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
      (preferences.contains('meal_context') ||
          preferences.contains('satiety'))) {
    // A requested eating occasion is scoped to recognized food categories;
    // never infer portion size or satiety from a catalog label.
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
  // Safety requests keep conservative existing catalog keyword behavior, without
  // claiming nutrition/ingredients as searchable hard facts.
  final keyword =
      literal?.trim() ??
      (analysis.isAllergenOrNutritionQuery
          ? _safetyCatalogKeyword(remaining)
          : remaining
                .replaceAll(_filler, ' ')
                .replaceAll(RegExp(r'[^a-z0-9\s-]'), ' ')
                .split(RegExp(r'\s+'))
                .where((s) => s.isNotEmpty && s.length >= 2)
                .join(' '));
  if (keyword.length > 500 || (stallName?.length ?? 0) > 120) {
    return const AiIntent(
      AiIntentKind.clarify,
      clarification:
          'Persingkat nama menu atau kantin agar pencarian dapat dipastikan.',
    );
  }
  // A generic fast-food request implies food, not the cheapest beverages.
  // Never replace an explicit category or a named-menu search, and do not
  // infer preparation time from this preference.
  if (!catalogOnly &&
      category == null &&
      literal == null &&
      keyword.isEmpty &&
      !analysis.isAllergenOrNutritionQuery &&
      preferences.contains('convenience') &&
      RegExp(r'\bcepat saji\b').hasMatch(lower)) {
    category = 'makanan';
  }
  final structured =
      literal != null ||
      RegExp(r'^(?:tampilkan|daftar|lihat)\b').hasMatch(lower) ||
      highest ||
      lowest ||
      analysis.maxBudget != null ||
      category != null ||
      stallName != null ||
      count != null;
  final hybrid =
      !catalogOnly &&
      (analysis.isAllergenOrNutritionQuery ||
          preferences.isNotEmpty ||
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
  // Explicit rank takes priority only if there are no incompatible soft constraints.
  if ((highest || lowest) && analysis.isAllergenOrNutritionQuery) {
    return const AiIntent(
      AiIntentKind.clarify,
      clarification:
          'Pilih dulu pencarian harga atau tanyakan keamanan makanan kepada pemilik kantin. Informasi alergen belum terverifikasi.',
    );
  }
  final extreme = highest || lowest;
  final limit = (count ?? (extreme ? 1 : 24)).clamp(1, 50).toInt();
  final query = AiCatalogQuery(
    keyword: keyword,
    category: category,
    stallName: stallName,
    maxPrice: analysis.maxBudget,
    exactName: literal?.trim(),
    sort: highest ? AiCatalogSort.priceDesc : AiCatalogSort.priceAsc,
    limit: limit,
    extreme: extreme,
    includeUnavailable: analysis.includeUnavailable,
  );
  return AiIntent(
    hybrid || (!structured && !catalogOnly)
        ? AiIntentKind.recommendation
        : AiIntentKind.deterministic,
    query: query,
    preferences: preferences,
    requestedCount: count,
  );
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
    r'\b(?:aman|bebas|alergi|alergen|nutrisi|gizi|kalori|halal|gluten|sertifikasi)\b',
  ).firstMatch(text);
  final product = safety == null ? text : text.substring(0, safety.start);
  return product
      .replaceAll(_filler, ' ')
      .replaceAll(RegExp(r'[^a-z0-9\s-]'), ' ')
      .split(RegExp(r'\s+'))
      .where((s) => s.length >= 2)
      .join(' ');
}
