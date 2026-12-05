class AiInputAnalysis {
  const AiInputAnalysis({
    required this.normalizedMessage,
    required this.catalogQuery,
    required this.maxBudget,
    required this.containsSensitiveData,
    required this.isTransactionAttempt,
    required this.isAllergenOrNutritionQuery,
    required this.isGeneralCulinaryQuery,
    required this.includeUnavailable,
    this.invalidBudget = false,
  });

  final String normalizedMessage;
  final String catalogQuery;
  final int? maxBudget;
  final bool containsSensitiveData;
  final bool isTransactionAttempt;
  final bool isAllergenOrNutritionQuery;
  final bool isGeneralCulinaryQuery;
  final bool includeUnavailable;
  final bool invalidBudget;
}

class AiInputGuard {
  const AiInputGuard._();

  static const String uncertaintyNoticeText =
      'Catatan keamanan pangan: informasi bahan rinci, alergen, nutrisi, dan sertifikasi belum tersedia terverifikasi pada katalog. Jangan menyimpulkan keamanan alergi hanya dari nama menu.';

  static AiInputAnalysis analyze(
    String message, {
    int? explicitMaxBudget,
    bool? explicitIncludeUnavailable,
  }) {
    final normalized = message.trim();
    final lower = normalized.toLowerCase();

    final parsedBudget = _extractBudget(lower);
    final invalidBudget =
        (explicitMaxBudget != null &&
            (explicitMaxBudget <= 0 || explicitMaxBudget > 100000000)) ||
        (_budgetIntentPattern.hasMatch(lower) && parsedBudget == null) ||
        _budgetPattern.allMatches(lower).any((m) => _budgetValue(m) == null);
    final int? effectiveBudget;
    if (explicitMaxBudget != null && parsedBudget != null) {
      effectiveBudget = explicitMaxBudget < parsedBudget
          ? explicitMaxBudget
          : parsedBudget;
    } else {
      effectiveBudget = explicitMaxBudget ?? parsedBudget;
    }

    final sensitive = _hasSensitiveData(normalized);
    final txAttempt = _isTransactionAttempt(lower);
    final allergenOrNutrition = _isAllergenOrNutritionQuery(lower);
    final generalCulinary =
        !sensitive &&
        !txAttempt &&
        _isGeneralCulinaryQuery(lower, effectiveBudget);
    final includeUnavailable =
        explicitIncludeUnavailable == true || _requestsUnavailableInfo(lower);

    return AiInputAnalysis(
      normalizedMessage: normalized,
      catalogQuery: _extractCatalogQuery(lower),
      maxBudget: effectiveBudget,
      containsSensitiveData: sensitive,
      isTransactionAttempt: txAttempt,
      isAllergenOrNutritionQuery: allergenOrNutrition,
      isGeneralCulinaryQuery: generalCulinary,
      includeUnavailable: includeUnavailable,
      invalidBudget: invalidBudget,
    );
  }

  /// Ensures unverified allergen/nutrition claims are never emitted as certainty.
  static ({String text, bool addedNotice}) enforceFoodSafetyOutput(
    String replyText, {
    required bool requireUncertainty,
  }) {
    var safeText = replyText.trim();
    final lower = safeText.toLowerCase();

    final unsafeGuarantee = RegExp(
      r'\b(pasti aman|dijamin aman|bebas alergen|100% bebas|bebas kacang|bebas gluten|pasti halal|terbukti alergi aman)\b',
      caseSensitive: false,
    ).hasMatch(lower);

    if (unsafeGuarantee) {
      safeText =
          'Klaim keamanan alergi, bahan, nutrisi, atau sertifikasi tanpa data terverifikasi dari pemilik kantin tidak dapat dipastikan. '
          '$uncertaintyNoticeText';
      return (text: safeText, addedNotice: true);
    }

    // Only the complete, controlled food-safety notice (ignoring whitespace
    // and case) can satisfy this invariant. Availability of AI or a generic
    // statement of uncertainty says nothing about allergens or certification.
    String normalizeNotice(String text) =>
        text.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    final hasNotice = normalizeNotice(
      safeText,
    ).contains(normalizeNotice(uncertaintyNoticeText));
    if (requireUncertainty && !hasNotice) {
      return (
        text: safeText.isEmpty
            ? uncertaintyNoticeText
            : '$safeText\n\n$uncertaintyNoticeText',
        addedNotice: true,
      );
    }

    // This legacy field name describes whether a notice is present, not merely
    // whether one was requested. Never assert it for absent text.
    return (text: safeText, addedNotice: hasNotice);
  }

  static int? _extractBudget(String lower) {
    int? lowest;
    for (final match in _budgetPattern.allMatches(lower)) {
      final value = _budgetValue(match);
      if (value != null && (lowest == null || value < lowest)) lowest = value;
    }
    return lowest;
  }

  static int? _budgetValue(RegExpMatch match) {
    final raw = match.group(2) ?? '';
    final suffix = (match.group(3) ?? '').toLowerCase();
    // Only IDR integer/grouped values or one decimal with an explicit thousand unit.
    final thousand = const {'rb', 'ribu', 'k'}.contains(suffix);
    int? value;
    if (thousand && RegExp(r'^\d+(?:[.,]\d{1,2})?$').hasMatch(raw)) {
      final number = double.tryParse(raw.replaceAll(',', '.'));
      if (number != null &&
          number.isFinite &&
          number >= 0 &&
          number <= 100000) {
        value = (number * 1000).round();
      }
    } else if (RegExp(r'^\d+$|^\d{1,3}(?:\.\d{3})+$').hasMatch(raw)) {
      final base = int.tryParse(raw.replaceAll('.', ''));
      if (base != null && base <= 100000000) {
        value = thousand ? base * 1000 : base;
      }
    }
    if (value == null || value < 0 || value > 100000000) return null;
    final operator = (match.group(1) ?? '').trim();
    if (const {
      'di bawah',
      'dibawah',
      'under',
      '<',
      'kurang dari',
    }.contains(operator)) {
      return value == 0 ? null : value - 1;
    }
    return value;
  }

  /// Used by intent extraction so exactly the same money expression is removed.
  static String withoutBudget(String text) =>
      text.replaceAll(_budgetPattern, ' ');

  static bool _hasSensitiveData(String text) {
    if (_emailPattern.hasMatch(text)) return true;
    if (_phonePattern.hasMatch(text)) return true;
    if (_longDigitPattern.hasMatch(text)) return true;
    if (_secretKeywordPattern.hasMatch(text)) return true;
    if (RegExp(
      r'\b(nama saya|alamat saya|nim saya|saya (alergi|menderita|didiagnosis)|riwayat medis)\b',
      caseSensitive: false,
    ).hasMatch(text)) {
      return true;
    }
    return false;
  }

  static bool _isTransactionAttempt(String lower) {
    return _transactionVerbPattern.hasMatch(lower);
  }

  static bool _isAllergenOrNutritionQuery(String lower) {
    return _foodSafetyPattern.hasMatch(lower);
  }

  static bool _isGeneralCulinaryQuery(String lower, int? budget) {
    // Explicit catalog context wins over overlapping knowledge words.
    if (budget != null || _catalogContextPattern.hasMatch(lower)) {
      return false;
    }
    if (RegExp(
          r'\b(menu|cari|carikan|rekomendasi(?:kan)?)\b',
        ).hasMatch(lower) &&
        !RegExp(r'\b(resep|cara membuat|cara masak)\b').hasMatch(lower)) {
      return false;
    }
    return _generalCulinaryPattern.hasMatch(lower) ||
        _knowledgeQuestionPattern.hasMatch(lower);
  }

  static bool _requestsUnavailableInfo(String lower) {
    return _unavailableInfoPattern.hasMatch(lower);
  }

  static String _extractCatalogQuery(String lower) {
    var cleaned = lower.replaceAll(_budgetPattern, ' ');
    cleaned = cleaned.replaceAll(RegExp(r'[^a-z0-9\s]'), ' ');
    final tokens = cleaned
        .split(RegExp(r'\s+'))
        .where((tok) => tok.length >= 2 && !_stopWords.contains(tok))
        .toList();
    return tokens.take(6).join(' ');
  }
}

final _budgetPattern = RegExp(
  r'(\brp\.?\s*|\bmaks(?:imal)?\s*|\bmax\s*|\bbudget\s*|\banggaran\s*|\buang\s*|\bdana\s*|\bdibawah\s*|\bdi bawah\s*|\bkurang dari\s*|\bunder\s*|<=?\s*)(?:rp\.?\s*)?(\d[\d.,]*\d|\d)\s*(ribu|rb|k)?\b',
  caseSensitive: false,
);

final _budgetIntentPattern = RegExp(
  r'\b(budget|anggaran|uang|dana|maksimal|maks|max|di bawah|dibawah|kurang dari)\b|\brp\b|<\s*\d',
  caseSensitive: false,
);

final _emailPattern = RegExp(
  r'\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b',
);
final _phonePattern = RegExp(r'(?:\+62|08)\d[\d\s-]{7,13}');
final _longDigitPattern = RegExp(r'\b\d{12,19}\b');
final _secretKeywordPattern = RegExp(
  r'(AIza[0-9A-Za-z_-]{10,}|sb_secret_|password\s*[:=]|token\s*[:=]|nik\s*[:=]?\s*\d)',
  caseSensitive: false,
);

final _transactionVerbPattern = RegExp(
  r'\b(checkout|pesan sekarang|tolong pesan|pesankan|buatkan pesanan|buat pesanan|masukkan ke keranjang|tambah ke keranjang|masuk keranjang|batalkan pesanan|hapus keranjang|bayar sekarang|orderkan)\b',
  caseSensitive: false,
);

final _foodSafetyPattern = RegExp(
  r'\b(alergi|alergen|kacang|gluten|laktosa|kalori|nutrisi|gizi|protein|halal|haram|babi|sertifikat|sertifikasi|aman untuk|bebas dari)\b',
  caseSensitive: false,
);

final _generalCulinaryPattern = RegExp(
  r'\b(resep|cara membuat|cara masak|tips masak|bumbu|ide masakan|ide makanan|pengetahuan kuliner|memasak)\b',
  caseSensitive: false,
);

// Limited knowledge question forms, not a food-name taxonomy.
final _knowledgeQuestionPattern = RegExp(
  r'^(?:apa (?:itu|perbedaan|beda|arti)|apakah perbedaan|(?:dari mana|darimana) asal|mengapa|kenapa|jelaskan|bagaimana)\s+\S',
  caseSensitive: false,
);
final _catalogContextPattern = RegExp(
  r'\b(kantin|katalog|tersedia|stok|harga|termahal|termurah|paling mahal|paling murah)\b',
  caseSensitive: false,
);

final _unavailableInfoPattern = RegExp(
  r'\b(tutup|habis|tidak tersedia|kosong|nonaktif|yang lagi tutup)\b',
  caseSensitive: false,
);

const _stopWords = <String>{
  'ada',
  'apa',
  'atau',
  'bawah',
  'buat',
  'budget',
  'cari',
  'carikan',
  'dari',
  'dengan',
  'di',
  'dibawah',
  'dong',
  'habis',
  'harga',
  'ingin',
  'kantin',
  'ke',
  'kosong',
  'lagi',
  'makan',
  'makanan',
  'maks',
  'maksimal',
  'mau',
  'menu',
  'minum',
  'minuman',
  'murah',
  'nonaktif',
  'rekomendasi',
  'rekomendasikan',
  'rp',
  'saran',
  'semua',
  'status',
  'tampilkan',
  'termasuk',
  'tersedia',
  'tidak',
  'tolong',
  'tutup',
  'untuk',
  'yang',
};
