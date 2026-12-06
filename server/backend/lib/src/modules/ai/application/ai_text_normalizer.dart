import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';

/// Pure Indonesian discourse normalizer & bounded catalog-backed token matcher.
/// Helps local parsing extract clean hard constraints and search terms without
/// becoming a closed keyword taxonomy: the original user prompt is still sent
/// verbatim to Gemini on recommendation/culinary turns.

/// Normalizes common Indonesian colloquial contractions and possessive/enclitic
/// suffixes on domain roots (never mutating quoted literal menu names).
String normalizeIndonesianForParsing(String lower) {
  var out = lower;
  // Normalize Indonesian "2" reduplication on letters (e.g. "seger2" -> "seger",
  // "murah2" -> "murah") without touching currency amounts like "15000" or "20k".
  out = out.replaceAllMapped(RegExp(r'\b([a-z]{3,})2\b'), (m) => m.group(1)!);
  const replacements = <String, String>{
    r'\bbudget(?:ku|mu|nya)\b': 'budget',
    r'\banggaran(?:ku|mu|nya)\b': 'anggaran',
    r'\bbatas(?:ku|nya)\b': 'batas',
    r'\buang(?:ku|nya)\b': 'uang',
    r'\bduit(?:ku|mu|nya)?\b': 'uang',
    r'\bdompet(?:ku|mu|nya)?\b': 'budget',
    r'\bdana(?:ku|nya)\b': 'dana',
    r'\bcuman\b': 'cuma',
    r'\budah\b': 'sudah',
    r'\bmendingan\b': 'mending',
    r'\bmakanan(?:nya)?\b': 'makanan',
    r'\bminuman(?:nya)?\b': 'minuman',
    r'\bcemilan(?:nya)?\b': 'camilan',
    r'\bcamilan(?:nya)?\b': 'camilan',
    r'\bngemil\b': 'camilan',
    r'\bmenu(?:nya)\b': 'menu',
    r'\bharga(?:nya)\b': 'harga',
    r'\bkantin(?:nya)\b': 'kantin',
    r'\bkantinya\b': 'kantin',
    r'\bsaranin\b': 'sarankan',
    r'\brekomendasiin\b': 'rekomendasikan',
    r'\brekomendasin\b': 'rekomendasikan',
    r'\bcariin\b': 'carikan',
    r'\bpilihin\b': 'pilihkan',
    r'\btampilin\b': 'tampilkan',
    r'\bliatin\b': 'tampilkan',
    r'\bliat\b': 'lihat',
    r'\bpengen\b': 'ingin',
    r'\bpingin\b': 'ingin',
    r'\bkepingin\b': 'ingin',
    r'\bnyari\b': 'cari',
    r'\bgimana\b': 'bagaimana',
    r'\bgmn\b': 'bagaimana',
    r'\bknp\b': 'mengapa',
    r'\bseger\b': 'segar',
    r'\bpedes\b': 'pedas',
    r'\blaper\b': 'lapar',
    r'\banget\b': 'hangat',
    r'\bpake\b': 'pakai',
    r'\byang\s+g[a]?k\s+pedas\b': 'yang tidak pedas',
    r'\b(?:gak|ga|nggak|ngga|enggak)\s+pedas\b': 'tidak pedas',
    r'\b(?:gak|ga|nggak|ngga|enggak)\s+mahal\b': 'tidak mahal',
    r'\b(?:gak|ga|nggak|ngga|enggak)\s+lama\b': 'tidak lama',
    r'\byg\b': 'yang',
    r'\bkalo\b': 'kalau',
    r'\bbgt\b': 'banget',
  };
  for (final entry in replacements.entries) {
    out = out.replaceAll(RegExp(entry.key), entry.value);
  }
  // Bounded 1-char typo normalization strictly for the 6 closed structural
  // domain keywords ("makann" -> "makanan", "minumn" -> "minuman", etc.).
  const structuralRoots = [
    'makanan',
    'minuman',
    'camilan',
    'rekomendasi',
    'maksimal',
    'budget',
  ];
  out = out.replaceAllMapped(RegExp(r'\b[a-z]{5,12}\b'), (m) {
    final tok = m.group(0)!;
    if (structuralRoots.contains(tok)) return tok;
    for (final root in structuralRoots) {
      if (tok.codeUnitAt(0) == root.codeUnitAt(0) &&
          (tok.length - root.length).abs() <= 1 &&
          _levenshteinAtMostOne(tok, root)) {
        return root;
      }
    }
    return tok;
  });
  return out.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Strips Indonesian situational/activity clauses ("buat kuliah",
/// "buat hilangin ngantuk", "habis kelas", "pas hujan") BEFORE preference-slot
/// removal so situational context reaches Gemini via `sanitizedPrompt` without
/// deleting dish names across gaps or stripping "habis" sold-out queries.
String stripSituationalClauses(String text, {bool includeUnavailable = false}) {
  final head = includeUnavailable
      ? r'buat|untuk|biar|supaya|sebelum|sesudah|setelah|sambil|pas|saat|ketika|waktu'
      : r'buat|untuk|biar|supaya|habis|abis|sebelum|sesudah|setelah|sambil|pas|saat|ketika|waktu';
  final pattern = RegExp(
    r'\b(?:' +
        head +
        r')\s+(?:kuliah|kelas|praktikum|ujian|kerja|kantor|nugas|belajar|olahraga|gym|hujan|istirahat(?:\s+siang)?|(?:hilangin|menghilangkan|usir|mengusir)\s+ngantuk|ngantuk|anak\s+kos|tanggal\s+tua|akhir\s+bulan|siang|pagi|sore|malam|hari\s+ini|buru-?buru|diet)\b',
  );
  return text.replaceAll(pattern, ' ');
}

/// Grammatical particles, politeness markers, and conversational verbs in
/// Indonesian that should not become mandatory SQL AND catalog keywords.
final discourseFillerPattern = RegExp(
  r'(?:^min\b)|\b(?:'
  r'ada|apa|apakah|cari|carikan|tolong|menu|makanan|minuman|camilan|makan|minum|'
  r'yang|untuk|dengan|saya|aku|kamu|kalian|mau|ingin|butuh|buat|biar|supaya|'
  r'beri|berikan|kasih|dong|nih|sih|deh|ya|yah|yuk|kak|bang|mas|mbak|'
  r'aja|saja|gak|ga|nggak|ngga|enggak|oke|ok|boleh|bisa|coba|kalau|'
  r'rekomendasi(?:kan)?|sarankan|saran|pilihan|pilihkan|daftar|list|'
  r'berapa|harga|kantin|katalog|tampilkan|lihat|semua|status|tersedia|'
  r'sekarang|hari ini|sedang|lagi|termasuk|tidak|habis|tutup|nonaktif|'
  r'dan|atau|di|dari|bernama|nama|jual|dijual|dapat|punya|lebih|mana|'
  r'sama|juga|dulu|banget|sekali|sesuatu|lain|lainnya|ini|itu|tadi|tersebut|'
  r'bagaimana|seperti|gitu|begitu|sesuai|enaknya|pas|haus|sore|siang|pagi|malam|'
  r'budget|anggaran|uang|dana'
  r')\b',
);

/// Cleans question/comparison prefixes and trailing question particles from a
/// culinary topic hint so follow-ups and culinary->catalog bridges carry clean
/// food subjects (e.g. "perbedaan soto ayam dan soto medan" -> "soto ayam dan soto medan").
String normalizeCulinaryTopicHint(String raw) {
  var cleaned = raw.trim().replaceAll(RegExp(r'[?!.]+$'), '').trim();
  cleaned = cleaned.replaceFirst(
    RegExp(
      r'^(?:apa\s+)?(?:perbedaan|bedanya|beda|asal\s+usul|asal|arti|pengertian|cara\s+(?:membuat|masak|bikin)|resep|tentang|seputar)\s+',
      caseSensitive: false,
    ),
    '',
  );
  cleaned = cleaned.replaceFirst(
    RegExp(r'^(?:makanan|minuman|hidangan|kuliner)\s+', caseSensitive: false),
    '',
  );
  cleaned = cleaned.replaceFirst(
    RegExp(r'\s+(?:apa|ya|sih|dong|nih)$', caseSensitive: false),
    '',
  );
  return cleaned.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Bounded catalog-backed token matcher with Levenshtein-1 typo tolerance
/// (tokens length >= 4) against hard-constraint-filtered catalog rows.
/// Strictly requires ALL query tokens to match (exact or Levenshtein-1), never
/// relaxing multi-token queries into partial OR matches (so absent dishes like
/// "jus durian", "mie ramen", or "sushi" return [] / catalog_no_match).
List<AiMenuRecommendation> matchCatalogWithTokenTolerance(
  List<AiMenuRecommendation> pool,
  String keyword, {
  bool descending = false,
}) {
  final tokens = keyword
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((t) => t.length >= 2)
      .toList(growable: false);
  if (tokens.isEmpty || pool.isEmpty) return const [];

  final scored = <({AiMenuRecommendation item, int score})>[];
  for (final item in pool) {
    final fields =
        '${item.name} ${item.category} ${item.description} ${item.stall.name}'
            .toLowerCase();
    final words = fields
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.length >= 2)
        .toSet();

    var totalScore = 0;
    var matchedAll = 0;
    for (final tok in tokens) {
      if (words.contains(tok)) {
        totalScore += 4;
        matchedAll++;
      } else if (tok.length >= 3 && fields.contains(tok)) {
        totalScore += 3;
        matchedAll++;
      } else if (tok.length >= 4 && _hasEditDistanceOne(tok, words)) {
        totalScore += 2;
        matchedAll++;
      }
    }
    if (matchedAll == tokens.length) {
      scored.add((item: item, score: totalScore));
    }
  }

  if (scored.isEmpty) return const [];
  scored.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    if (byScore != 0) return byScore;
    return descending
        ? b.item.price.compareTo(a.item.price)
        : a.item.price.compareTo(b.item.price);
  });
  return scored.map((e) => e.item).toList(growable: false);
}

bool _hasEditDistanceOne(String token, Set<String> words) {
  for (final w in words) {
    if (w.length < 4) continue;
    if ((w.length - token.length).abs() > 1) continue;
    if (_levenshteinAtMostOne(token, w)) return true;
  }
  return false;
}

bool _levenshteinAtMostOne(String a, String b) {
  if (a == b) return true;
  final la = a.length, lb = b.length;
  if ((la - lb).abs() > 1) return false;
  var i = 0, j = 0, edits = 0;
  while (i < la && j < lb) {
    if (a.codeUnitAt(i) == b.codeUnitAt(j)) {
      i++;
      j++;
    } else {
      edits++;
      if (edits > 1) return false;
      if (la > lb) {
        i++;
      } else if (lb > la) {
        j++;
      } else {
        i++;
        j++;
      }
    }
  }
  if (i < la || j < lb) edits++;
  return edits <= 1;
}

final _preferenceTraitPatterns = <String, RegExp>{
  'berkuah': RegExp(r'\b(?:berkuah|kuah(?:nya)?)\b'),
  'kering': RegExp(r'\b(?:kering)\b'),
  'hangat': RegExp(r'\b(?:hangat|panas)\b'),
  'dingin': RegExp(r'\b(?:dingin|adem)\b'),
  'segar': RegExp(r'\b(?:segar)\b'),
  'tidak_pedas': RegExp(r'\b(?:tidak\s+pedas)\b'),
  'pedas': RegExp(r'(?<!tidak\s)\b(?:pedas)\b'),
  'manis': RegExp(r'\b(?:manis)\b'),
  'gurih': RegExp(r'\b(?:gurih)\b'),
  'renyah': RegExp(r'\b(?:renyah|krispi|crispy|garing)\b'),
  'ringan': RegExp(r'\b(?:ringan)\b'),
  'goreng': RegExp(r'\b(?:gorengan|digoreng)\b'),
  'bakar': RegExp(r'\b(?:dibakar)\b'),
  'rebus': RegExp(r'\b(?:rebusan|direbus)\b'),
  'kukus': RegExp(r'\b(?:kukusan|dikukus)\b'),
  'mengenyangkan': RegExp(r'\b(?:mengenyangkan|kenyang|lapar)\b'),
  'porsi_besar': RegExp(r'\b(?:porsi\s+besar)\b'),
  'cepat_saji': RegExp(r'\b(?:cepat\s+saji)\b'),
  'praktis': RegExp(r'\b(?:praktis|tidak\s+lama|cepat|buru[- ]buru)\b'),
  'dibawa_pulang': RegExp(r'\b(?:dibawa\s+pulang)\b'),
  'sarapan': RegExp(r'\b(?:sarapan|makan\s+pagi)\b'),
  'makan_siang': RegExp(r'\b(?:makan\s+siang)\b'),
  'makan_sore': RegExp(r'\b(?:makan\s+sore)\b'),
  'makan_malam': RegExp(r'\b(?:makan\s+malam)\b'),
  'bekal': RegExp(r'\b(?:bekal)\b'),
  'hemat': RegExp(r'\b(?:hemat|ekonomis|terjangkau|tidak\s+mahal)\b'),
};

const _contradictoryTraits = <String, Set<String>>{
  'hangat': {'dingin'},
  'dingin': {'hangat'},
  'berkuah': {'kering'},
  'kering': {'berkuah'},
  'pedas': {'tidak_pedas'},
  'tidak_pedas': {'pedas'},
  'goreng': {'rebus', 'kukus'},
  'rebus': {'goreng'},
  'kukus': {'goreng'},
  'sarapan': {'makan_siang', 'makan_sore', 'makan_malam'},
  'makan_siang': {'sarapan', 'makan_sore', 'makan_malam'},
  'makan_sore': {'sarapan', 'makan_siang', 'makan_malam'},
  'makan_malam': {'sarapan', 'makan_siang', 'makan_sore'},
};

const _softTraitLexemeAlternation =
    r'berkuah|kuahnya|kuah|kering|hangat|panas|dingin|adem|segar|pedas|manis|gurih|renyah|krispi|crispy|garing|ringan|gorengan|digoreng|dibakar|rebusan|direbus|kukusan|dikukus|mengenyangkan|porsi\s+besar|cepat\s+saji|praktis|dibawa\s+pulang|hemat';

/// Matches explicit conversational removal of an active prior soft trait
/// (e.g. "gak usah yang berkuah", "tidak perlu hangat", "bukan yang krispi").
/// Deliberately requires `yang` after `bukan`/`gak mau` so catalog exclusions
/// like "bukan gorengan" go to `_excludeBukan` and Turn-1 negations like
/// "gak mau pedas" are caught by `_negatedTraitPattern` instead of swallowed.
final _softTraitRemovalHead = RegExp(
  r'\b(?:(?:tidak|gak|ga|nggak|ngga|enggak)\s+(?:usah|perlu)\s+(?:yang\s+)?|(?:bukan|(?:tidak|gak|ga|nggak|ngga|enggak)\s+(?:mau|pengen|ingin))\s+yang\s+)(' +
      _softTraitLexemeAlternation +
      r')\b',
);

/// Matches ANY negated or avoided trait expression (e.g. "tidak dingin",
/// "gak manis", "tidak berkuah", "tidak digoreng", "tidak terlalu pedas",
/// "pantang pedas", "hindari pedas", "bukan pedas", "gak mau manis") EXCEPT
/// the three canonical positive-mapped soft phrases (`tidak pedas`,
/// `tidak mahal`, `tidak lama`).
final _negatedTraitPattern = RegExp(
  r'\b(tidak|gak|ga|nggak|ngga|enggak|jangan|bukan|tanpa|pantang|hindari|anti|kurang|non)\s+(?:(terlalu|usah|perlu|mau|pengen|ingin)\s+)?(?:yang\s+)?(' +
      _softTraitLexemeAlternation +
      r')\b',
);

final _preferenceClearPattern = RegExp(
  r'\b(?:tanpa\s+preferensi|hapus\s+preferensi|bebas\s+apa\s+aja|apa\s+aja\s+deh|terserah\s+apa\s+aja)\b',
);

List<String> _traitsFromPhrase(String phrase) {
  final found = <String>[];
  for (final entry in _preferenceTraitPatterns.entries) {
    if (entry.value.hasMatch(phrase) && !found.contains(entry.key)) {
      found.add(entry.key);
    }
  }
  return found;
}

/// Extracts soft-preference traits explicitly targeted for removal
/// (e.g. "gak usah yang berkuah", "bukan yang krispi"). Callers MUST still
/// verify that the removed traits were actually active in `prior.preferenceTraits`
/// on follow-up turns; otherwise fail closed instead of silently swallowing!
({List<String> removed, String remaining}) extractRemovedPreferenceTraits(
  String normalizedLower,
) {
  final removed = <String>[];
  final remaining = normalizedLower.replaceAllMapped(_softTraitRemovalHead, (
    m,
  ) {
    final phrase = m.group(1) ?? '';
    for (final trait in _traitsFromPhrase(phrase)) {
      if (!removed.contains(trait)) removed.add(trait);
    }
    return ' , ';
  });
  return (removed: List<String>.unmodifiable(removed), remaining: remaining);
}

/// Detects negated or avoided attribute expressions that CANNOT be safely
/// converted into positive soft traits (excluding canonical `tidak pedas`,
/// `tidak mahal`, `tidak lama`, and `bukan gorengan` which belongs to SQL
/// `_excludeBukan`).
bool hasUnrepresentableNegatedTrait(String normalizedLower) {
  for (final m in _negatedTraitPattern.allMatches(normalizedLower)) {
    final neg = m.group(1) ?? '';
    final mod = m.group(2) ?? '';
    final trait = m.group(3) ?? '';
    // Allow canonical positive-mapped soft phrase "tidak pedas" (no modifier)
    if (neg == 'tidak' && mod.isEmpty && trait == 'pedas') continue;
    // Allow "bukan gorengan" to be handled as a concrete catalog exclusion by _excludeBukan
    if (neg == 'bukan' && mod.isEmpty && trait == 'gorengan') continue;
    return true;
  }
  return false;
}

String _stripNegatedTraitSpans(String normalizedLower) =>
    normalizedLower.replaceAllMapped(_negatedTraitPattern, (m) {
      final neg = m.group(1) ?? '';
      final mod = m.group(2) ?? '';
      final trait = m.group(3) ?? '';
      if (neg == 'tidak' && mod.isEmpty && trait == 'pedas') {
        return m.group(0)!;
      }
      return ' , ';
    });

bool isPreferenceClearIntent(String normalizedLower) =>
    _preferenceClearPattern.hasMatch(normalizedLower);

/// Extracts optional canonical soft-preference traits from normalized text.
/// Strips negated/avoided trait spans first so negated traits can NEVER be
/// inverted into positive preference traits.
List<String> extractPreferenceTraits(String normalizedLower) {
  final safeText = _stripNegatedTraitSpans(normalizedLower);
  final traits = <String>[];
  for (final entry in _preferenceTraitPatterns.entries) {
    if (entry.value.hasMatch(safeText) && !traits.contains(entry.key)) {
      traits.add(entry.key);
    }
  }
  // If direct single-turn contradiction (e.g. "hangat dan dingin"), drop both
  // conflicting members so contradictory traits are never persisted.
  final filtered = <String>[];
  for (final t in traits) {
    final conflicts = _contradictoryTraits[t];
    if (conflicts != null && traits.any(conflicts.contains)) {
      continue;
    }
    filtered.add(t);
  }
  return List<String>.unmodifiable(filtered.take(6));
}

/// Merges prior and newly requested soft-preference traits deterministically:
/// resolves semantic opposites, applies explicit removals/resets, and enforces
/// the 6-trait bound by prioritizing newest traits over oldest prior traits.
List<String> mergePreferenceTraits(
  List<String> prior,
  List<String> added, {
  List<String> removed = const [],
  bool replaceAll = false,
  int maxTraits = 6,
}) {
  final keptPrior = <String>[];
  if (!replaceAll) {
    for (final p in prior) {
      if (removed.contains(p)) continue;
      if (added.contains(p)) continue;
      final conflicts = _contradictoryTraits[p];
      if (conflicts != null && added.any(conflicts.contains)) continue;
      keptPrior.add(p);
    }
  }
  final merged = <String>[
    ...keptPrior,
    ...added.where((t) => !removed.contains(t)),
  ];
  if (merged.length <= maxTraits) return List<String>.unmodifiable(merged);
  // Bounded overflow: preserve newest traits first (tail of list).
  return List<String>.unmodifiable(merged.sublist(merged.length - maxTraits));
}

const _traitLexicalSignals = <String, List<String>>{
  'berkuah': [
    'kuah',
    'soto',
    'bakso',
    'sop',
    'sup',
    'rawon',
    'seblak',
    'gulai',
    'kari',
    'sayur',
    'bubur',
    'mie ayam',
    'mie kuah',
    'mi kuah',
    'cuko',
    'santan',
  ],
  'kering': [
    'goreng',
    'bakar',
    'geprek',
    'penyet',
    'crispy',
    'krispi',
    'kering',
    'panggang',
  ],
  'hangat': [
    'hangat',
    'panas',
    'kuah',
    'soto',
    'bakso',
    'sop',
    'sup',
    'rawon',
    'wedang',
    'bubur',
  ],
  'dingin': [
    'es ',
    r'es\b',
    'dingin',
    'ice',
    'jus',
    'milkshake',
    'boba',
    'puding',
    'salad',
  ],
  'segar': ['segar', 'es ', 'jeruk', 'jus', 'buah', 'lemon', 'teh'],
  'pedas': [
    'pedas',
    'geprek',
    'sambal',
    'balado',
    'rica',
    'penyet',
    'seblak',
    'rujak',
    'cabai',
  ],
  'tidak_pedas': [
    'manis',
    'kecap',
    'bening',
    'original',
    'kaldu',
    'sop',
    'sup',
    'soto',
  ],
  'manis': [
    'manis',
    'kecap',
    'madu',
    'cokelat',
    'coklat',
    'gula',
    'karamel',
    'susu',
    'pisang',
  ],
  'gurih': [
    'gurih',
    'kaldu',
    'soto',
    'bakso',
    'goreng',
    'ayam',
    'telur',
    'keju',
  ],
  'renyah': [
    'renyah',
    'goreng',
    'crispy',
    'krispi',
    'keripik',
    'cireng',
    'bakwan',
    'tahu',
    'risoles',
  ],
  'ringan': [
    'camilan',
    'ringan',
    'roti',
    'kue',
    'puding',
    'buah',
    'siomay',
    'risoles',
  ],
  'goreng': [
    'goreng',
    'geprek',
    'penyet',
    'bakwan',
    'cireng',
    'risoles',
    'lumpia',
  ],
  'bakar': ['bakar', 'panggang', 'sate'],
  'rebus': ['rebus', 'sop', 'sup', 'soto', 'bakso', 'kuah'],
  'kukus': ['kukus', 'siomay', 'dimsum', 'brownies', 'lapis'],
  'mengenyangkan': [
    'nasi',
    'mie',
    'mi ',
    'ayam',
    'rendang',
    'soto',
    'bakso',
    'paket',
    'komplit',
  ],
  'porsi_besar': ['komplit', 'spesial', 'jumbo', 'paket', 'besar'],
  'sarapan': ['nasi', 'bubur', 'roti', 'telur', 'kopi', 'teh', 'soto'],
};

const _traitSqlProbeSeeds = <String, List<String>>{
  'berkuah': ['soto', 'bakso', 'kuah', 'sop'],
  'hangat': ['hangat', 'kuah', 'soto', 'panas'],
  'dingin': ['es', 'jus', 'dingin'],
  'segar': ['es', 'jus', 'segar'],
  'pedas': ['geprek', 'sambal', 'pedas'],
  'manis': ['manis', 'cokelat', 'madu'],
  'goreng': ['goreng'],
  'bakar': ['bakar'],
  'kukus': ['kukus', 'siomay'],
  'kering': ['goreng', 'bakar'],
};

/// Returns at most 2 bounded lexical probe seeds for traits so Boundary 1
/// (eligible population -> 50-row SQL pool) can surface trait-relevant dishes
/// within the <=5 catalog RPC budget without modifying hard constraints.
List<String> softProbeSeedsForTraits(List<String> traits, {int maxSeeds = 2}) {
  final seeds = <String>[];
  for (final trait in traits) {
    final candidates = _traitSqlProbeSeeds[trait];
    if (candidates == null) continue;
    for (final seed in candidates) {
      if (!seeds.contains(seed)) {
        seeds.add(seed);
        if (seeds.length >= maxSeeds) return List<String>.unmodifiable(seeds);
      }
    }
  }
  return List<String>.unmodifiable(seeds);
}

/// Computes a purely advisory lexical correlation score between a verified
/// catalog card and active soft preference traits. Never drops cards and never
/// claims unverified catalog attributes.
int scoreCandidateByPreferenceTraits(
  AiMenuRecommendation item,
  List<String> traits,
) {
  if (traits.isEmpty) return 0;
  final text = '${item.name} ${item.category} ${item.description}'
      .toLowerCase();
  var score = 0;
  for (final trait in traits) {
    final signals = _traitLexicalSignals[trait];
    if (signals == null) continue;
    var matchedTrait = false;
    for (final sig in signals) {
      if (sig.endsWith(r'\b')) {
        final word = sig.substring(0, sig.length - 2);
        if (RegExp('\\b${RegExp.escape(word)}\\b').hasMatch(text)) {
          matchedTrait = true;
          break;
        }
      } else if (text.contains(sig)) {
        matchedTrait = true;
        break;
      }
    }
    if (matchedTrait) {
      score += item.name.toLowerCase().contains(trait) ? 3 : 2;
    }
  }
  return score;
}

/// Softly prioritizes trait-correlated candidates inside an already
/// hard-constraint-verified candidate pool (Boundary 2: 50 pool -> 16 provider
/// window) while keeping all remaining verified candidates intact in original
/// stratified order.
List<AiMenuRecommendation> prioritizeCandidatesByPreferenceTraits(
  List<AiMenuRecommendation> pool,
  List<String> traits,
) {
  if (traits.isEmpty || pool.length <= 1) return pool;
  final indexed = [
    for (var i = 0; i < pool.length; i++)
      (
        item: pool[i],
        score: scoreCandidateByPreferenceTraits(pool[i], traits),
        idx: i,
      ),
  ];
  if (indexed.every((e) => e.score == 0)) return pool;
  indexed.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    return byScore != 0 ? byScore : a.idx.compareTo(b.idx);
  });
  return indexed.map((e) => e.item).toList(growable: false);
}
