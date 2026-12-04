import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_input_guard.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_catalog_query.dart';

/// Only explicit, confidently structured catalog requests bypass the provider.
AiCatalogQuery? parseCatalogIntent(AiInputAnalysis analysis) {
  if (analysis.containsSensitiveData || analysis.isTransactionAttempt ||
      analysis.isAllergenOrNutritionQuery || analysis.isGeneralCulinaryQuery ||
      RegExp(r'\b(resep|cara membuat|cara masak)\b').hasMatch(analysis.normalizedMessage.toLowerCase())) {
    return null;
  }
  final lower = analysis.normalizedMessage.toLowerCase();
  final highest = RegExp(r'\b(termahal|paling mahal|harga tertinggi)\b').hasMatch(lower);
  final lowest = RegExp(r'\b(termurah|paling murah|harga terendah)\b').hasMatch(lower);
  if (highest && lowest) {
    return const AiCatalogQuery(keyword: '',
        clarification: 'Pilih harga tertinggi atau terendah.');
  }
  if ((highest || lowest || analysis.maxBudget != null) &&
      RegExp(r'\b(makanan|camilan)\b').hasMatch(lower) && RegExp(r'\bminuman\b').hasMatch(lower)) {
    return const AiCatalogQuery(keyword: '', clarification: 'Pilih kategori makanan atau minuman.');
  }
  // Preferences that require interpretation remain in the hybrid path.
  if (RegExp(r'\b(cocok|kenyang|sehat|menurut|bandingkan|enak|favorit|pedas|manis)\b').hasMatch(lower)) {
    return null;
  }
  if (!highest && !lowest && analysis.maxBudget == null) return null;
  String? category;
  final categories = RegExp(r'\b(makanan utama|makanan berat|makanan ringan|makanan penutup|camilan|makanan|minuman)\b')
      .allMatches(lower).map((m) => m.group(0)!).toSet();
  if (categories.length > 1) {
    return const AiCatalogQuery(keyword: '',
      clarification: 'Pilih satu kategori agar pencarian harga dapat dipastikan.');
  }
  category = categories.isEmpty ? null : categories.single;
  final count = RegExp(r'\b(\d{1,3})\s+(?:menu|makanan|minuman|camilan|rekomendasi)\b').firstMatch(lower);
  final explicitCount = int.tryParse(count?.group(1) ?? '');
  final extreme = highest || lowest;
  final limit = (explicitCount ?? (extreme ? 1 : 24)).clamp(1, 50).toInt();
  // Strip recognized structure before extracting a keyword; stall matching is exact.
  var remaining = lower.replaceAll(RegExp(r'(?:di bawah|dibawah|under|maksimal|maks|max|budget|anggaran|rp\.?|<=?)\s*(?:rp\.?\s*)?\d[\d.,]*\s*(?:ribu|rb|k)?\b'), ' ');
  remaining = remaining.replaceAll(RegExp(r'\b(termahal|termurah|paling mahal|paling murah|harga tertinggi|harga terendah)\b'), ' ');
  final stall = RegExp(r'\bdi\s+(.+)$').firstMatch(remaining);
  final rawStall = stall?.group(1)?.trim().replaceAll(RegExp(r'[?!.]+$'), '').trim();
  final stallName = rawStall == 'kantin' || rawStall == 'kantin cerdas' ? null : rawStall;
  if (stall != null) remaining = remaining.substring(0, stall.start);
  if (category != null) remaining = remaining.replaceAll(RegExp('\\b$category\\b'), ' ');
  remaining = remaining.replaceAll(RegExp(r'\b\d{1,3}\b'), ' ');
  final keyword = AiInputGuard.analyze(remaining).catalogQuery;
  return AiCatalogQuery(keyword: keyword, category: category, stallName: stallName,
      maxPrice: analysis.maxBudget, sort: highest ? AiCatalogSort.priceDesc : AiCatalogSort.priceAsc,
      limit: limit, extreme: extreme, includeUnavailable: analysis.includeUnavailable);
}
