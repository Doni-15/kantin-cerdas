import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_catalog_prompt_safety.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_grounded_explanation.dart';
import 'dart:convert';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_catalog_query.dart';

import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_input_guard.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider_config.dart';

AiChatResult buildAiFallbackResponse({
  required AiProviderConfig config,
  required AiInputAnalysis analysis,
  required List<AiMenuRecommendation> catalogMatches,
  required AiQuotaSnapshot quota,
  required AiResponseStatus status,
  required String fallbackReason,
  int? matchingCount,
  List<String> preferences = const [],
  int? requestedCount,
}) {
  final baseText = _buildCatalogFallbackCopy(
    analysis: analysis,
    catalogMatches: catalogMatches,
    status: status,
    fallbackReason: fallbackReason,
    matchingCount: matchingCount,
    preferences: preferences,
    requestedCount: requestedCount,
  );
  final safeText = AiInputGuard.enforceFoodSafetyOutput(
    baseText,
    requireUncertainty: analysis.isAllergenOrNutritionQuery,
  );

  return AiChatResult(
    status: status,
    reply: safeText.text,
    recommendations: catalogMatches,
    isGeneralCulinary: false,
    isVerifiedCatalogData:
        catalogMatches.isNotEmpty || fallbackReason == 'catalog_no_match',
    hasUncertaintyNotice: safeText.addedNotice,
    fallbackUsed: true,
    fallbackReason: fallbackReason,
    quota: quota,
    providerEnabled: config.enabled,
    providerModel: config.model,
    appliedMaxBudget: analysis.maxBudget,
  );
}

({String text, bool addedNotice}) buildAiReadOnlyOrderReply(
  List<AiMenuRecommendation> matches, {
  required int? maxBudget,
  required bool requireUncertainty,
}) {
  final buffer = StringBuffer(
    'Food Assistant bersifat read-only sehingga tidak dapat menambahkan item ke keranjang atau melakukan checkout otomatis. ',
  );
  if (matches.isNotEmpty) {
    buffer.write(
      'Silakan ketuk tombol "Lihat Detail" pada kartu menu di bawah untuk memilih porsi, catatan, lalu memasukkan ke keranjang secara manual.',
    );
  } else if (maxBudget != null) {
    buffer.write(
      'Tidak ada menu yang dapat dipesan dengan budget maksimal ${formatIdr(maxBudget)} saat ini.',
    );
  } else {
    buffer.write(
      'Silakan buka menu melalui kartu rekomendasi atau tab Cari, lalu ketuk "Lihat Detail" untuk memesan.',
    );
  }
  return AiInputGuard.enforceFoodSafetyOutput(
    buffer.toString(),
    requireUncertainty: requireUncertainty,
  );
}

String formatIdr(int amount) {
  final digits = amount.abs().toString();
  final buffer = StringBuffer(amount < 0 ? '-Rp' : 'Rp');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write('.');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

String _buildCatalogFallbackCopy({
  required AiInputAnalysis analysis,
  required List<AiMenuRecommendation> catalogMatches,
  required AiResponseStatus status,
  required String fallbackReason,
  int? matchingCount,
  List<String> preferences = const [],
  int? requestedCount,
}) {
  if (fallbackReason == 'catalog_food_safety') {
    return 'Keamanan dan kandungan menu ini belum dapat dipastikan dari katalog. '
        'Konfirmasi bahan, alergen, dan risiko kontaminasi silang kepada pemilik kantin. '
        'Jika keamanan terkait alergi tidak dapat dipastikan, hindari mengonsumsi menu tersebut. '
        'Kartu yang ditampilkan hanya cocok dengan filter katalog, bukan rekomendasi yang telah dinyatakan aman. '
        'Jawaban ini tidak menggunakan kuota AI.';
  }
  if (fallbackReason == 'catalog_no_match') {
    return 'Belum ada menu yang memenuhi kriteria'
        '${analysis.maxBudget == null ? '' : ' dengan batas ${formatIdr(analysis.maxBudget!)}'}. '
        'Coba ubah kata kunci atau anggaran secara manual.';
  }
  final header = switch (fallbackReason) {
    'catalog_retrieval_unavailable' =>
      'Pencarian katalog belum dapat diselesaikan. Coba lagi nanti.',
    'catalog_large_result' =>
      'Jumlah yang diminta melebihi batas analisis AI per jawaban. Berikut pilihan berdasarkan filter katalog tanpa menggunakan kuota AI.',
    'no_safe_provider_candidates' =>
      'Pilihan katalog belum dapat diproses oleh AI.',
    'timeout' || 'networkError' =>
      'AI belum menyelesaikan jawaban. Permintaan sebelumnya mungkin tetap terhitung pada kuota.',
    'response_safety_blocked' =>
      'AI tidak dapat memberikan jawaban untuk pertanyaan ini.',
    _ when status == AiResponseStatus.quotaExhausted =>
      'Kuota AI harian habis dan direset pukul 00:00 WIB.',
    _ when status == AiResponseStatus.aiUnavailable =>
      'AI sementara belum dapat memberikan jawaban.',
    _ => 'AI belum tersedia.',
  };
  if (analysis.isGeneralCulinaryQuery) {
    return '$header Kamu tetap bisa mencari menu di kantin.';
  }
  if (catalogMatches.isEmpty) {
    return '$header Belum ada pilihan yang dapat diverifikasi untuk ditampilkan saat ini.';
  }
  final summary = StringBuffer('$header\n\n');
  if (matchingCount != null) {
    summary.write('$matchingCount menu cocok dengan filter awal; ');
  }
  summary.write('${catalogMatches.length} pilihan terverifikasi ditampilkan');
  if (analysis.maxBudget != null) {
    summary.write(' dengan batas ${formatIdr(analysis.maxBudget!)}');
  }
  summary.write('.');
  if (requestedCount != null && requestedCount > catalogMatches.length) {
    summary.write(
      ' Dari $requestedCount yang diminta, hanya ${catalogMatches.length} pilihan dapat ditampilkan dalam batas respons.',
    );
  }
  if (preferences.isNotEmpty) {
    summary.write(
      ' Preferensi rasa, porsi, dan waktu penyajian belum dapat dipastikan dari katalog.',
    );
  }
  if (catalogMatches.any((item) => !item.isOrderable)) {
    summary.write(
      ' Menu yang tidak dapat dipesan hanya ditampilkan sebagai informasi.',
    );
  }
  return summary.toString();
}

String buildDeterministicCatalogText(
  AiCatalogQuery query,
  AiCatalogSelection selection,
  List<AiMenuRecommendation> cards, {
  int? requestedCount,
}) {
  if (cards.isEmpty) {
    return selection.totalKnown && selection.matchingCount == 0
        ? 'Belum ada menu yang memenuhi filter tersebut.'
        : 'Belum ada kartu yang dapat dipastikan dari hasil pencarian. Coba perjelas nama menu atau filter.';
  }
  final scope = query.category == 'makanan'
      ? 'makanan (termasuk Camilan)'
      : query.category ?? 'menu';
  final buffer = StringBuffer();
  if (query.extreme && selection.totalKnown) {
    final highest = query.sort == AiCatalogSort.priceDesc;
    buffer.write(
      'Harga ${highest ? 'tertinggi' : 'terendah'} $scope: ${formatIdr(cards.first.price)}. ',
    );
    if (selection.tieCount > 1) {
      buffer.write('Ada ${selection.tieCount} menu dengan harga yang sama. ');
    }
  }
  buffer.write(
    selection.totalKnown
        ? 'Menampilkan ${cards.length} dari ${selection.matchingCount} menu yang cocok'
        : 'Menampilkan ${cards.length} hasil yang berhasil diperiksa; jumlah total belum dapat dipastikan',
  );
  if (query.maxPrice != null) {
    buffer.write(' (batas ${formatIdr(query.maxPrice!)})');
  }
  buffer.write('.');
  if (requestedCount != null && requestedCount > cards.length) {
    buffer.write(
      ' Dari $requestedCount yang diminta, ${cards.length} dapat ditampilkan dalam batas sistem.',
    );
  }
  return buffer.toString();
}

/// Keep a ranked prefix, never truncate JSON or silently skip higher ranks.
/// Conservative payload budget leaves room for response metadata and reply.
List<AiMenuRecommendation> boundedCatalogCards(
  List<AiMenuRecommendation> items,
) {
  final result = <AiMenuRecommendation>[];
  var bytes = 2;
  for (final item in items.take(50)) {
    final size = utf8.encode(jsonEncode(item.toJson())).length + 1;
    if (bytes + size > 56 * 1024) break;
    bytes += size;
    result.add(item);
  }
  return result;
}

/// Render only provider-selected reasons that can be verified from current DB
/// cards. No model prose, prices, identities or availability claims are copied.
String buildGroundedRecommendationText(
  List<AiMenuRecommendation> cards,
  Map<String, List<String>> reasons, {
  required int? maxBudget,
  int? requestedCount,
  int? matchingCount,
  List<String> preferences = const [],
}) {
  final buffer = StringBuffer(
    'Ada ${cards.length} pilihan terverifikasi'
    '${matchingCount == null ? '' : ' dari $matchingCount menu yang cocok dengan filter'}.',
  );
  if (requestedCount != null && requestedCount > cards.length) {
    buffer.write(
      ' Dari $requestedCount yang diminta, ${cards.length} pilihan berhasil diverifikasi.',
    );
  }
  if (preferences.isNotEmpty) {
    buffer.write(
      ' Kesesuaian selera, porsi, atau waktu penyajian tidak dijamin.',
    );
  }
  for (final (index, card) in cards.indexed) {
    final verified = <String>[];
    for (final code in (reasons[card.id] ?? const <String>[]).take(4).toSet()) {
      switch (code) {
        case 'within_budget' when maxBudget != null && card.price <= maxBudget:
          verified.add('sesuai batas anggaran');
        case 'available_now' when card.isOrderable:
          verified.add('tercatat dapat dipesan saat verifikasi');
        case 'lower_price' when cards.any((other) => other.price > card.price):
          verified.add('lebih murah daripada pilihan lain yang ditampilkan');
        case 'compare_options' when cards.length > 1:
          verified.add('dapat dibandingkan dengan pilihan lain');
      }
    }
    if (verified.isNotEmpty) {
      buffer.write('\nPilihan ${index + 1}: ${verified.join('; ')}.');
    }
  }
  return buffer.toString();
}

String _formatBlockSuffix(String rawBlock) {
  final safe = safeProviderBlock(rawBlock);
  if (safe == null) return '';
  return RegExp(r'^blok\b', caseSensitive: false).hasMatch(safe)
      ? ' ($safe)'
      : ' (Blok $safe)';
}

String _formatPriceScopePhrase({
  int? minPrice,
  int? maxBudget,
  bool strictMaxBudget = false,
}) {
  if (minPrice != null && maxBudget != null) {
    return ' di kisaran ${formatIdr(minPrice)} sampai ${formatIdr(maxBudget)}';
  }
  if (maxBudget != null) {
    return strictMaxBudget
        ? ' di bawah ${formatIdr(maxBudget + 1)}'
        : ' maksimal ${formatIdr(maxBudget)}';
  }
  if (minPrice != null) {
    return ' mulai ${formatIdr(minPrice)}';
  }
  return '';
}

/// Compositional Indonesian realizer for G2-Lite validated discourse metadata.
/// Model selects discourse focus; PostgreSQL supplies 100% of catalog facts.
/// Never translates angles into unverified subjective claims (taste/satiety/
/// portion/guaranteed serving time).
String renderGroundedExplanation(
  AiGroundedExplanation plan,
  List<AiMenuRecommendation> cards, {
  int? minPrice,
  required int? maxBudget,
  bool strictMaxBudget = false,
}) {
  if (cards.isEmpty) {
    return 'Belum ada pilihan terverifikasi yang dapat ditampilkan.';
  }
  final scopePhrase = _formatPriceScopePhrase(
    minPrice: minPrice,
    maxBudget: maxBudget,
    strictMaxBudget: strictMaxBudget,
  );
  final sentences = <String>[];

  if (cards.length == 1) {
    final c = cards.single;
    final block = _formatBlockSuffix(c.stall.block);
    final statusText = c.isOrderable
        ? 'dan tercatat dapat dipesan saat ini'
        : 'yang saat ini ${c.availabilityLabel.toLowerCase()}';
    final lead = plan.selectionRationale == AiG2SelectionRationale.budgetMatch
        ? 'Untuk pilihan yang sesuai anggaran$scopePhrase, kamu bisa mempertimbangkan '
        : 'Pilihan yang cocok$scopePhrase adalah ';
    sentences.add(
      '$lead${c.name} seharga ${formatIdr(c.price)} dari ${c.stall.name}$block '
      'kategori ${c.category}, $statusText.',
    );
    if (maxBudget != null && c.price <= maxBudget) {
      final remaining = maxBudget - c.price;
      if (remaining > 0) {
        sentences.add(
          'Jika memilih menu ini, masih ada sisa anggaran ${formatIdr(remaining)}.',
        );
      }
    }
    if (plan.comparisonFocus == AiG2ComparisonFocus.waitEstimate &&
        c.stall.waitMinutes > 0) {
      sentences.add(
        'Menurut catatan katalog, estimasi antrean stan sekitar ${c.stall.waitMinutes} menit (dapat berubah tergantung kondisi kantin).',
      );
    }
  } else {
    final intro = switch (plan.selectionRationale) {
      AiG2SelectionRationale.budgetMatch =>
        'Berikut ${cards.length} pilihan terverifikasi yang sesuai kriteria$scopePhrase:',
      AiG2SelectionRationale.categoryVariety =>
        'Berikut ${cards.length} pilihan dari beberapa kategori berbeda$scopePhrase yang bisa kamu pertimbangkan:',
      AiG2SelectionRationale.stallVariety =>
        'Berikut ${cards.length} pilihan dari beberapa kantin berbeda$scopePhrase:',
      AiG2SelectionRationale.comparisonPick =>
        'Kamu bisa membandingkan ${cards.length} pilihan terverifikasi berikut$scopePhrase:',
      _ =>
        'Berikut ${cards.length} pilihan terverifikasi$scopePhrase yang tersedia:',
    };

    final itemSummaries = <String>[];
    for (var i = 0; i < cards.length; i++) {
      final c = cards[i];
      final block = _formatBlockSuffix(c.stall.block);
      final availability = c.isOrderable
          ? 'dapat dipesan'
          : c.availabilityLabel.toLowerCase();
      final prefix = i == 0
          ? ''
          : i == cards.length - 1
          ? 'serta '
          : 'sedangkan ';
      itemSummaries.add(
        '$prefix${c.name} (${formatIdr(c.price)}, ${c.category} di ${c.stall.name}$block, $availability)',
      );
    }
    sentences.add('$intro ${itemSummaries.join('; ')}.');

    switch (plan.comparisonFocus) {
      case AiG2ComparisonFocus.price:
        final sorted = List<AiMenuRecommendation>.of(cards)
          ..sort((a, b) => a.price.compareTo(b.price));
        final cheapest = sorted.first;
        final priciest = sorted.last;
        final diff = priciest.price - cheapest.price;
        if (diff == 0) {
          sentences.add(
            'Seluruh pilihan tersebut memiliki harga yang sama yaitu ${formatIdr(cheapest.price)}.',
          );
        } else {
          sentences.add(
            'Untuk perbandingan harga, opsi paling hemat adalah ${cheapest.name} (${formatIdr(cheapest.price)}), lebih rendah ${formatIdr(diff)} dibanding ${priciest.name}.',
          );
        }
      case AiG2ComparisonFocus.category:
        final cats = cards.map((c) => c.category).toSet().toList();
        sentences.add(
          cats.length > 1
              ? 'Pilihan ini mencakup kategori ${cats.join(', ')}.'
              : 'Semua pilihan tersebut berada pada kategori ${cats.single}.',
        );
      case AiG2ComparisonFocus.stall:
        final stalls = cards.map((c) => c.stall.name).toSet().toList();
        sentences.add(
          'Menu berasal dari ${stalls.length} kantin berbeda (${stalls.join(', ')}).',
        );
      case AiG2ComparisonFocus.waitEstimate:
        final withWait = cards.where((c) => c.stall.waitMinutes > 0).toList();
        if (withWait.isNotEmpty) {
          withWait.sort(
            (a, b) => a.stall.waitMinutes.compareTo(b.stall.waitMinutes),
          );
          final fastest = withWait.first;
          final slowest = withWait.last;
          sentences.add(
            fastest.stall.waitMinutes == slowest.stall.waitMinutes
                ? 'Estimasi antrean stan pada katalog tercatat sekitar ${fastest.stall.waitMinutes} menit (bersifat perkiraan dan dapat berubah).'
                : 'Estimasi antrean stan di katalog berkisar ${fastest.stall.waitMinutes}–${slowest.stall.waitMinutes} menit (bersifat perkiraan dan dapat berubah).',
          );
        }
      case AiG2ComparisonFocus.none:
        break;
    }
  }

  final hasTasteOrPortion =
      plan.qualifiers.contains(AiG2Qualifier.tasteUnverified) ||
      plan.qualifiers.contains(AiG2Qualifier.portionUnverified);
  if (hasTasteOrPortion) {
    sentences.add(
      'Catatan: detail rasa dan porsi tidak tercatat di katalog sehingga bisa dikonfirmasi langsung ke penjual.',
    );
  }
  if (plan.qualifiers.contains(AiG2Qualifier.prepTimeEstimateOnly) &&
      plan.comparisonFocus != AiG2ComparisonFocus.waitEstimate) {
    sentences.add(
      'Estimasi waktu tunggu pada katalog merupakan perkiraan stan dan dapat berubah.',
    );
  }

  switch (plan.followUpSlot) {
    case AiG2FollowUpSlot.budget:
      sentences.add(
        'Kalau punya batas anggaran tertentu, beri tahu saja agar pilihannya bisa dipersempit.',
      );
    case AiG2FollowUpSlot.category:
      sentences.add(
        'Mau difokuskan ke makanan utama, camilan, atau minuman?',
      );
    case AiG2FollowUpSlot.stall:
      sentences.add('Ada kantin tertentu yang sedang kamu incar?');
    case AiG2FollowUpSlot.none:
      break;
  }

  return sentences.join(' ');
}
