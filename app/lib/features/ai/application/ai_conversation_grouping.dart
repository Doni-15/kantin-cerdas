import 'package:kantin_cerdas/features/ai/data/models/ai_models.dart';

/// Kelompok tanggal riwayat percakapan Bow Wow berdasarkan kalender Asia/Jakarta (WIB, UTC+7).
enum AiConversationDateGroup {
  today('Hari ini'),
  yesterday('Kemarin'),
  last7Days('7 hari terakhir'),
  older('Lebih lama');

  const AiConversationDateGroup(this.label);

  final String label;
}

class AiConversationGroupSection {
  const AiConversationGroupSection({
    required this.group,
    required this.conversations,
  });

  final AiConversationDateGroup group;
  final List<AiConversationSummaryDto> conversations;
}

final RegExp _strictControlCharsPattern = RegExp(r'[\x00-\x1F\x7F]');
final RegExp _whitespaceRunPattern = RegExp(r'\s+');

/// Panjang maksimum judul percakapan dalam Unicode code points (konsisten dengan
/// `char_length()` PostgreSQL dan `.runes.length` Dart backend; Decision 3).
const int kcAiMaxConversationTitleLength = 80;

/// Mengonversi timestamp ke tanggal kalender Asia/Jakarta (UTC+7 tanpa DST).
DateTime jakartaCalendarDate(DateTime timestamp) {
  final jakarta = timestamp.toUtc().add(const Duration(hours: 7));
  return DateTime.utc(jakarta.year, jakarta.month, jakarta.day);
}

/// Mengklasifikasikan timestamp ke grup tanggal Asia/Jakarta yang tidak overlap.
AiConversationDateGroup classifyJakartaDateGroup(
  DateTime itemTimestamp,
  DateTime now,
) {
  final today = jakartaCalendarDate(now);
  final itemDay = jakartaCalendarDate(itemTimestamp);
  final diffDays = today.difference(itemDay).inDays;
  if (diffDays <= 0) return AiConversationDateGroup.today;
  if (diffDays == 1) return AiConversationDateGroup.yesterday;
  if (diffDays <= 7) return AiConversationDateGroup.last7Days;
  return AiConversationDateGroup.older;
}

/// Mengelompokkan daftar percakapan menurut `updatedAt` (fallback `createdAt`)
/// dalam zona waktu Asia/Jakarta, mempertahankan urutan input dan menyembunyikan grup kosong.
List<AiConversationGroupSection> groupConversationsByJakartaDate(
  List<AiConversationSummaryDto> conversations,
  DateTime now,
) {
  final buckets = <AiConversationDateGroup, List<AiConversationSummaryDto>>{
    for (final g in AiConversationDateGroup.values)
      g: <AiConversationSummaryDto>[],
  };

  for (final conv in conversations) {
    final parsed =
        DateTime.tryParse(conv.updatedAt) ?? DateTime.tryParse(conv.createdAt);
    final group = parsed == null
        ? AiConversationDateGroup.older
        : classifyJakartaDateGroup(parsed, now);
    buckets[group]!.add(conv);
  }

  return [
    for (final g in AiConversationDateGroup.values)
      if (buckets[g]!.isNotEmpty)
        AiConversationGroupSection(
          group: g,
          conversations: List<AiConversationSummaryDto>.unmodifiable(
            buckets[g]!,
          ),
        ),
  ];
}

/// Menormalisasi judul percakapan (trim + gabungkan spasi ganda).
String normalizeConversationTitle(String raw) =>
    raw.trim().replaceAll(_whitespaceRunPattern, ' ');

/// Validasi judul percakapan konsisten lintas Flutter, Dart backend, dan PostgreSQL
/// menggunakan hitungan Unicode code points (`.runes.length`).
String? validateConversationTitle(String raw) {
  if (_strictControlCharsPattern.hasMatch(raw)) {
    return 'Judul tidak boleh mengandung baris baru atau karakter kontrol.';
  }
  final normalized = normalizeConversationTitle(raw);
  final codePoints = normalized.runes.length;
  if (codePoints == 0) {
    return 'Judul percakapan tidak boleh kosong.';
  }
  if (codePoints > kcAiMaxConversationTitleLength) {
    return 'Judul maksimal $kcAiMaxConversationTitleLength karakter.';
  }
  return null;
}
