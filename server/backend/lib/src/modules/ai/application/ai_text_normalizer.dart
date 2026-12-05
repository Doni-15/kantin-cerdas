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
  out = out.replaceAllMapped(
    RegExp(r'\b([a-z]{3,})2\b'),
    (m) => m.group(1)!,
  );
  const replacements = <String, String>{
    r'\bbudget(?:ku|mu|nya)\b': 'budget',
    r'\banggaran(?:ku|mu|nya)\b': 'anggaran',
    r'\bbatas(?:ku|nya)\b': 'batas',
    r'\buang(?:ku|nya)\b': 'uang',
    r'\bdana(?:ku|nya)\b': 'dana',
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
