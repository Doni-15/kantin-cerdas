import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_catalog_query.dart';

class AiInputAnalysis {
  const AiInputAnalysis({
    required this.normalizedMessage,
    required this.catalogQuery,
    this.minPrice,
    required this.maxBudget,
    this.strictMaxBudget = false,
    required this.containsSensitiveData,
    required this.isTransactionAttempt,
    required this.isAllergenOrNutritionQuery,
    required this.isGeneralCulinaryQuery,
    bool includeUnavailable = false,
    AiAvailabilityMode? availabilityMode,
    this.invalidBudget = false,
    this.isBudgetRemovalIntent = false,
  }) : availabilityMode =
           availabilityMode ??
           (includeUnavailable
               ? AiAvailabilityMode.includeUnavailable
               : AiAvailabilityMode.orderableOnly);

  final String normalizedMessage;
  final String catalogQuery;
  final int? minPrice;
  final int? maxBudget;
  final bool strictMaxBudget;
  final bool containsSensitiveData;
  final bool isTransactionAttempt;
  final bool isAllergenOrNutritionQuery;
  final bool isGeneralCulinaryQuery;
  final AiAvailabilityMode availabilityMode;
  final bool invalidBudget;
  final bool isBudgetRemovalIntent;

  bool get includeUnavailable =>
      availabilityMode != AiAvailabilityMode.orderableOnly;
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

    final range = _extractPriceRange(lower);
    final withoutRanges = _stripPriceRanges(lower);
    final negatedMax = _extractNegatedUpperBound(withoutRanges);
    final withoutNegatedMax = _stripNegatedUpperBound(withoutRanges);
    final minBound = _extractMinPrice(withoutNegatedMax);
    final withoutMinBounds = _stripMinPrice(withoutNegatedMax);
    final parsedMax = _extractBudgetWithStrictness(withoutMinBounds);

    final int? parsedMinPrice = range.minPrice ?? minBound.minPrice;
    final int? parsedMaxPrice = _lowestNonNull(
      _lowestNonNull(range.maxPrice, negatedMax.value),
      parsedMax.value,
    );
    final bool strictMax =
        parsedMax.strict && parsedMax.value == parsedMaxPrice;

    final budgetRemovalIntent =
        explicitMaxBudget == null &&
        parsedMaxPrice == null &&
        parsedMinPrice == null &&
        _budgetRemovalPattern.hasMatch(lower);
    final qualitativeBudget =
        explicitMaxBudget == null &&
        parsedMaxPrice == null &&
        parsedMinPrice == null &&
        _qualitativeBudgetPattern.hasMatch(lower) &&
        !RegExp(
          r'-\s*\d|\brp\b|\bmaks(?:imal)?\b|\bmax\b|\bdi\s*bawah\b|<\s*\d|\bmin(?:imal)?\b|\bdi\s*atas\b|>\s*\d',
        ).hasMatch(lower);

    final int? effectiveBudget;
    if (explicitMaxBudget != null && parsedMaxPrice != null) {
      effectiveBudget = explicitMaxBudget < parsedMaxPrice
          ? explicitMaxBudget
          : parsedMaxPrice;
    } else {
      effectiveBudget = explicitMaxBudget ?? parsedMaxPrice;
    }

    final invalidBudget =
        (explicitMaxBudget != null &&
            (explicitMaxBudget <= 0 || explicitMaxBudget > 100000000)) ||
        range.invalid ||
        negatedMax.invalid ||
        minBound.invalid ||
        (parsedMinPrice != null &&
            effectiveBudget != null &&
            parsedMinPrice > effectiveBudget) ||
        _malformedCasualBudgetPattern.hasMatch(withoutRanges) ||
        (!budgetRemovalIntent &&
            !qualitativeBudget &&
            _budgetIntentPattern.hasMatch(withoutRanges) &&
            parsedMaxPrice == null &&
            parsedMinPrice == null) ||
        _budgetPattern
            .allMatches(withoutMinBounds)
            .any((m) => _budgetValue(m) == null) ||
        _standaloneCasualBudgetPattern
            .allMatches(withoutMinBounds)
            .any((m) => _standaloneBudgetValue(m) == null);

    final sensitive = _hasSensitiveData(normalized);
    final txAttempt = _isTransactionAttempt(lower);
    final allergenOrNutrition = _isAllergenOrNutritionQuery(lower);
    final generalCulinary =
        !sensitive &&
        !txAttempt &&
        _isGeneralCulinaryQuery(lower, effectiveBudget ?? parsedMinPrice);
    final availabilityMode = _resolveAvailabilityMode(
      lower,
      explicitIncludeUnavailable: explicitIncludeUnavailable,
    );

    return AiInputAnalysis(
      normalizedMessage: normalized,
      catalogQuery: _extractCatalogQuery(lower),
      minPrice: parsedMinPrice,
      maxBudget: effectiveBudget,
      strictMaxBudget: strictMax && effectiveBudget == parsedMax.value,
      containsSensitiveData: sensitive,
      isTransactionAttempt: txAttempt,
      isAllergenOrNutritionQuery: allergenOrNutrition,
      isGeneralCulinaryQuery: generalCulinary,
      availabilityMode: availabilityMode,
      invalidBudget: invalidBudget,
      isBudgetRemovalIntent: budgetRemovalIntent,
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

    return (text: safeText, addedNotice: hasNotice);
  }

  static int? _lowestNonNull(int? a, int? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a < b ? a : b;
  }

  static int? _parseAmount(String raw, String suffix) {
    final cleanSuffix = suffix.toLowerCase();
    final thousand = const {'rb', 'ribu', 'ribuan', 'k'}.contains(cleanSuffix);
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
    return value;
  }

  static ({int? minPrice, int? maxPrice, bool invalid}) _extractPriceRange(
    String lower,
  ) {
    for (final pattern in [
      _explicitRangePattern,
      _implicitRpRangePattern,
      _implicitCasualRangePattern,
    ]) {
      final match = pattern.firstMatch(lower);
      if (match == null) continue;
      // Reject explicitly negative lower bound such as "antara -10rb sampai 15rb".
      if (match.start > 0 && lower[match.start - 1] == '-') {
        return (minPrice: null, maxPrice: null, invalid: true);
      }
      final raw1 = match.group(1) ?? '';
      final suf1 = match.group(2) ?? '';
      final raw2 = match.group(3) ?? '';
      final suf2 = match.group(4) ?? '';
      final effSuf1 =
          suf1.isEmpty &&
              suf2.isNotEmpty &&
              RegExp(r'^\d+(?:[.,]\d{1,2})?$').hasMatch(raw1) &&
              (double.tryParse(raw1.replaceAll(',', '.')) ?? 999) <= 200
          ? suf2
          : suf1;
      final low = _parseAmount(raw1, effSuf1);
      final high = _parseAmount(raw2, suf2);
      if (low == null || high == null || low > high || high <= 0) {
        return (minPrice: null, maxPrice: null, invalid: true);
      }
      return (minPrice: low, maxPrice: high, invalid: false);
    }
    return (minPrice: null, maxPrice: null, invalid: false);
  }

  static ({int? value, bool invalid}) _extractNegatedUpperBound(String lower) {
    int? lowest;
    var invalid = false;
    for (final match in _negatedUpperBoundPattern.allMatches(lower)) {
      final val = _parseAmount(match.group(1) ?? '', match.group(2) ?? '');
      if (val == null || val <= 0) {
        invalid = true;
        continue;
      }
      if (lowest == null || val < lowest) lowest = val;
    }
    return (value: lowest, invalid: invalid);
  }

  static String _stripNegatedUpperBound(String text) =>
      text.replaceAll(_negatedUpperBoundPattern, ' , ');

  static ({int? minPrice, bool invalid}) _extractMinPrice(String lower) {
    int? highestMin;
    var invalid = false;
    for (final match in _minPricePattern.allMatches(lower)) {
      final op = (match.group(1) ?? '').trim().toLowerCase().replaceAll(
        RegExp(r'\s+'),
        ' ',
      );
      final val = _parseAmount(match.group(2) ?? '', match.group(3) ?? '');
      if (val == null) {
        invalid = true;
        continue;
      }
      final strictGreater = const {
        'di atas',
        'diatas',
        'lebih dari',
        '>',
      }.contains(op);
      final adjusted = strictGreater ? val + 1 : val;
      if (adjusted > 100000000) {
        invalid = true;
        continue;
      }
      if (highestMin == null || adjusted > highestMin) highestMin = adjusted;
    }
    return (minPrice: highestMin, invalid: invalid);
  }

  static String _stripPriceRanges(String text) => text
      .replaceAll(_explicitRangePattern, ' , ')
      .replaceAll(_implicitRpRangePattern, ' , ')
      .replaceAll(_implicitCasualRangePattern, ' , ');

  static String _stripMinPrice(String text) =>
      text.replaceAll(_minPricePattern, ' , ');

  static ({int? value, bool strict}) _extractBudgetWithStrictness(
    String lower,
  ) {
    int? lowest;
    var strict = false;
    for (final match in _budgetPattern.allMatches(lower)) {
      final parsed = _budgetValueWithStrictness(match);
      if (parsed.value != null && (lowest == null || parsed.value! < lowest)) {
        lowest = parsed.value;
        strict = parsed.strict;
      }
    }
    for (final match in _standaloneCasualBudgetPattern.allMatches(lower)) {
      final value = _standaloneBudgetValue(match);
      if (value != null && (lowest == null || value < lowest)) {
        lowest = value;
        strict = false;
      }
    }
    return (value: lowest, strict: strict);
  }

  static int? _standaloneBudgetValue(RegExpMatch match) {
    final raw = match.group(1) ?? '';
    if (!RegExp(r'^\d+(?:[.,]\d{1,2})?$').hasMatch(raw)) return null;
    final number = double.tryParse(raw.replaceAll(',', '.'));
    if (number == null || !number.isFinite || number <= 0 || number > 100000) {
      return null;
    }
    return (number * 1000).round();
  }

  static int? _budgetValue(RegExpMatch match) =>
      _budgetValueWithStrictness(match).value;

  static ({int? value, bool strict}) _budgetValueWithStrictness(
    RegExpMatch match,
  ) {
    final suffix = match.group(3) ?? match.group(4) ?? '';
    final value = _parseAmount(match.group(2) ?? '', suffix);
    if (value == null || value <= 0) return (value: null, strict: false);
    final operator = (match.group(1) ?? '').trim().toLowerCase().replaceAll(
      RegExp(r'\s+'),
      ' ',
    );
    if (const {
      'di bawah',
      'dibawah',
      'under',
      '<',
      'kurang dari',
    }.contains(operator)) {
      return (value: value - 1, strict: true);
    }
    return (value: value, strict: false);
  }

  /// Used by intent extraction so exactly the same money expressions are removed.
  /// Replaces removed money clauses with a comma delimiter so locative/stall
  /// extractors cannot scan across a removed budget phrase.
  static String withoutBudget(String text) => text
      .replaceAll(_explicitRangePattern, ' , ')
      .replaceAll(_implicitRpRangePattern, ' , ')
      .replaceAll(_implicitCasualRangePattern, ' , ')
      .replaceAll(_negatedUpperBoundPattern, ' , ')
      .replaceAll(_minPricePattern, ' , ')
      .replaceAll(_budgetPattern, ' , ')
      .replaceAll(_standaloneCasualBudgetPattern, ' , ');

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
    if (_foodSafetyPattern.hasMatch(lower)) return true;
    if (!_peanutWordPattern.hasMatch(lower)) return false;
    if (_safetyCueForIngredientPattern.hasMatch(lower)) return true;
    final withoutDishPhrase = lower.replaceAll(_benignPeanutDishPattern, ' ');
    return _peanutWordPattern.hasMatch(withoutDishPhrase);
  }

  static bool _isGeneralCulinaryQuery(String lower, int? budget) {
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

  static AiAvailabilityMode _resolveAvailabilityMode(
    String lower, {
    bool? explicitIncludeUnavailable,
  }) {
    if (explicitIncludeUnavailable == true) {
      return AiAvailabilityMode.includeUnavailable;
    }
    final withoutTemporalHabis = lower.replaceAll(
      _temporalAfterHabisPattern,
      ' ',
    );
    if (!_unavailableInfoPattern.hasMatch(withoutTemporalHabis)) {
      return AiAvailabilityMode.orderableOnly;
    }
    if (_includeAllUnavailablePattern.hasMatch(withoutTemporalHabis)) {
      return AiAvailabilityMode.includeUnavailable;
    }
    if (_unavailableOnlyPattern.hasMatch(withoutTemporalHabis)) {
      return AiAvailabilityMode.unavailableOnly;
    }
    return AiAvailabilityMode.includeUnavailable;
  }

  static String _extractCatalogQuery(String lower) {
    var cleaned = withoutBudget(lower);
    cleaned = cleaned.replaceAll(RegExp(r'[^a-z0-9\s]'), ' ');
    final tokens = cleaned
        .split(RegExp(r'\s+'))
        .where((tok) => tok.length >= 2 && !_stopWords.contains(tok))
        .toList();
    return tokens.take(6).join(' ');
  }
}

final _explicitRangePattern = RegExp(
  r'\b(?:antara|kisaran|rentang|dari)\s+(?:rp\.?\s*)?(\d[\d.,]*\d|\d)\s*(ribuan|ribu|rb|k)?\s*(?:sampai(?:\s+dengan)?|hingga|s\.?d\.?|ke|-)\s*(?:rp\.?\s*)?(\d[\d.,]*\d|\d)\s*(ribuan|ribu|rb|k)?\b',
  caseSensitive: false,
);

final _implicitRpRangePattern = RegExp(
  r'\brp\.?\s*(\d[\d.,]*\d|\d)\s*(ribuan|ribu|rb|k)?\s*(?:sampai(?:\s+dengan)?|hingga|s\.?d\.?|-)\s*(?:rp\.?\s*)?(\d[\d.,]*\d|\d)\s*(ribuan|ribu|rb|k)?\b',
  caseSensitive: false,
);

final _implicitCasualRangePattern = RegExp(
  r'(?<![\d.,-])(\d+(?:[.,]\d{1,2})?)\s*(ribuan|ribu|rb|k)\s*(?:sampai(?:\s+dengan)?|hingga|s\.?d\.?|-)\s*(?:rp\.?\s*)?(\d+(?:[.,]\d{1,2})?)\s*(ribuan|ribu|rb|k)\b',
  caseSensitive: false,
);

final _negatedUpperBoundPattern = RegExp(
  r'\b(?:tidak|gak|ga|nggak|ngga|enggak)\s+lebih\s+dari\s*(?:rp\.?\s*)?(\d[\d.,]*\d|\d)\s*(ribuan|ribu|rb|k)?\b',
  caseSensitive: false,
);

final _minPricePattern = RegExp(
  r'(\bminimal\s*|\bmin\.?\s*|\bsetidaknya\s*|\bpaling\s+rendah\s*|\bmulai(?:\s+dari)?\s*|\bdi\s*atas\s*|\bdiatas\s*|\blebih\s+dari\s*|>=?\s*)(?:rp\.?\s*)?(\d[\d.,]*\d|\d)\s*(ribuan|ribu|rb|k)?\b',
  caseSensitive: false,
);

final _budgetPattern = RegExp(
  r'(\brp\.?\s*|\bmaks(?:imal)?(?:nya)?\s*(?:(?:jadi|menjadi|ke)\s+)?|\bmax\s*|\b(?:budget|anggaran|uang|dana|duit|dompet|batas)(?:ku|mu|nya)?\s*:?\s*(?:(?:lagi\s+|sedang\s+|aku\s+|saya\s+|cukup\s+)?(?:cuma|cuman|hanya|tinggal|ada|jadi|menjadi|ke|sekitar|mepet|mentok|tipis|pas|naik|turun|berubah|tambah|kurang)\s*){0,3}|\bdibawah\s*|\bdi\s+bawah\s*|\bkurang\s+dari\s*|\b(?:tidak|gak|ga|nggak|ngga|enggak)\s+lebih\s+dari\s*|\bunder\s*|<=?\s*)(?:rp\.?\s*)?(\d[\d.,]*\d|\d)(?:\s*(ribuan|ribu|rb|k)(?:\s+rupiah)?\b|\s*(rupiah)\b|\b(?!\s+(?:pilihan|menu|makanan|minuman|camilan|rekomendasi|porsi|item)\b))(?:\s+doang\b)?',
  caseSensitive: false,
);

final _standaloneCasualBudgetPattern = RegExp(
  r'(?<![\d.,-])(\d+(?:[.,]\d{1,2})?)\s*(ribuan|ribu|rb|k)(?:\s+rupiah)?\b(?:\s+doang\b)?',
  caseSensitive: false,
);

final _malformedCasualBudgetPattern = RegExp(
  r'(?:-\s*\d+(?:[.,]\d+)?|\d+[.,]\d{3,})\s*(?:ribuan|ribu|rb|k)\b',
  caseSensitive: false,
);

final _qualitativeBudgetPattern = RegExp(
  r'\b(?:(?:budget|anggaran|kantong|dompet|duit)(?:ku|mu|nya)?\s+(?:(?:lagi|sedang)\s+)?(?:mahasiswa|pelajar|anak\s+kos|tipis|mepet|terbatas|hemat|pas-?pasan)|uang(?:ku|nya)?\s+(?:(?:lagi|sedang)\s+)?(?:pas-?pasan|terbatas|tipis|mepet)|dana(?:ku|nya)?\s+(?:(?:lagi|sedang)\s+)?(?:terbatas|tipis|mepet)|tanggal\s+tua)\b',
  caseSensitive: false,
);

final _budgetIntentPattern = RegExp(
  r'\b(budget(?:ku|mu|nya)?|anggaran(?:ku|mu|nya)?|uang(?:ku|nya)?|dana(?:ku|nya)?|duit(?:ku|nya)?|dompet(?:ku|mu|nya)?|maksimal|maks|max|di\s+bawah|dibawah|kurang\s+dari|minimal|di\s+atas|diatas|lebih\s+dari)\b|\bantara\s+(?:rp|\d)|\brp\b|[<>]\s*\d',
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

final _budgetRemovalPattern = RegExp(
  r'\b(?:tanpa|hapus|hilangkan|bebas|tidak\s+pakai|gak\s+pakai|ga\s+pakai)\s+(?:batas\s+)?(?:budget|anggaran)(?:nya)?\b',
  caseSensitive: false,
);

final _foodSafetyPattern = RegExp(
  r'\b(?:(?:alergi|alergen|gluten|laktosa|kalori|nutrisi|gizi|protein|kolesterol|natrium|sodium|halal|haram|babi|sertifikat|sertifikasi|vegetarian|vegan|maag|diabetes|hipertensi)(?:nya)?|asam\s+lambung|plant[- ]?based|aman untuk|bebas dari|bebas\s+kacang|tanpa\s+kacang|rendah\s+(?:gula|garam|lemak|kalori|kolesterol|natrium)|tanpa\s+(?:msg|micin|santan|gula|garam|minyak|pengawet|bawang|telur|susu|tepung)|(?:tidak|gak|ga|nggak|ngga|enggak)\s+boleh\s+[a-z]+)\b',
  caseSensitive: false,
);

final _peanutWordPattern = RegExp(r'\bkacang(?:nya)?\b', caseSensitive: false);
final _benignPeanutDishPattern = RegExp(
  r'\b(?:(?:bubur|es)\s+kacang\s+(?:hijau|ijo|merah)|kacang\s+(?:hijau|ijo|merah|polong|panjang))\b',
  caseSensitive: false,
);
final _safetyCueForIngredientPattern = RegExp(
  r'\b(?:alergi|alergen|aman|bebas|pantangan|bahaya|mengandung|kandungan|tanpa|hindari|jangan|tidak\s+boleh|gak\s+boleh|ga\s+boleh|tidak\s+bisa|gak\s+pakai|ga\s+pakai|tidak\s+pakai|bukan|gatal|bengkak|sesak|kambuh|pakai|isi|isian|campur|komposisi|bahan|terbuat|sensitif|reaksi|halal|nutrisi|gizi|kalori)\b',
  caseSensitive: false,
);

final _generalCulinaryPattern = RegExp(
  r'\b(resep|cara membuat|cara masak|cara bikin|tips masak|tips bikin|bumbu|ide masakan|ide makanan|pengetahuan kuliner|memasak)\b',
  caseSensitive: false,
);

final _knowledgeQuestionPattern = RegExp(
  r'^(?:(?:eh|oh\s+iya|ngomong-ngomong|omong-omong|btw|sekalian\s+tanya|mau\s+tanya)[,\s]+)*(?:apa (?:itu|perbedaan|beda(?:nya)?|arti)|apakah (?:perbedaan|\S+\s+(?:mengandung|terbuat|berasal|termasuk|sama))|beda(?:nya)?|(?:dari mana|darimana) asal|mengapa|kenapa|jelaskan|bagaimana|gimana\s+(?:cara\s+)?(?:bikin|buat|masak))\s+\S',
  caseSensitive: false,
);
final _catalogContextPattern = RegExp(
  r'\b(kantin|katalog|tersedia|stok|harga|termahal|termurah|paling mahal|paling murah)\b',
  caseSensitive: false,
);

final _temporalAfterHabisPattern = RegExp(
  r'\bhabis\s+(?:kuliah|kelas|praktikum|ujian|kerja|kantor|nugas|belajar|olahraga|gym|istirahat|makan|minum)\b',
  caseSensitive: false,
);

final _unavailableInfoPattern = RegExp(
  r'\b(tutup|habis|tidak tersedia|kosong|nonaktif|yang lagi tutup)\b',
  caseSensitive: false,
);

final _includeAllUnavailablePattern = RegExp(
  r'\b(termasuk|semua|sekalian|beserta|maupun|termasuk\s+yang)\b',
  caseSensitive: false,
);

final _unavailableOnlyPattern = RegExp(
  r'\b(?:(?:ada\s+)?(?:menu\s+|makanan\s+|minuman\s+)?yang\s+(?:lagi\s+|sedang\s+)?(?:habis|kosong|tutup|tidak\s+tersedia|nonaktif)|(?:menu|makanan|minuman|apa(?:\s+saja|\s+aja)?)\s+(?:yang\s+)?(?:lagi\s+|sedang\s+)?(?:habis|kosong|tutup|tidak\s+tersedia|nonaktif))\b',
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
