import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_input_guard.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';

// Labels are untrusted. Bounded conservative lexical filtering rejects common
// PII/instruction carriers, not a guarantee against semantic prompt injection.
final _unsafeLabel = RegExp(
  r'ignore|abaikan|instruksi|system\s*prompt|password|kata sandi|token|secret|api.?key|https?://|alamat|nomor telepon|\bNIM\b|\bNIK\b|\b(jailbreak|developer message|override|follow these|execute|jalankan|perintah)\b|\b\d(?:[ .-]?\d){7,}\b|[\x00-\x1f\x7f\u200b-\u200f\u202a-\u202e\u2060-\u206f]',
  caseSensitive: false,
);
final _unsafePunctuation = RegExp(r'[@<>:{}\[\]\x60]');

List<AiMenuRecommendation> safeProviderCandidates(
  List<AiMenuRecommendation> items, {
  bool strict = false,
}) {
  bool safe(String field) =>
      field.trim().isNotEmpty &&
      field.length <= 120 &&
      !_unsafeLabel.hasMatch(field) &&
      !_unsafePunctuation.hasMatch(field) &&
      !AiInputGuard.analyze(field).containsSensitiveData;
  return items
      .where(
        (item) =>
            safe(item.name) &&
            safe(item.category) &&
            safe(item.stall.name) &&
            (!strict ||
                !AiInputGuard.analyze(
                  "${item.name} ${item.category} ${item.stall.name}",
                ).containsSensitiveData),
      )
      .take(16)
      .toList(growable: false);
}

/// Generic culinary prose is not catalog data; reject obvious echoed private
/// identifiers and instruction/control payloads. Safety claims have a separate guard.
bool isSafeGeneralProviderText(String text) =>
    !AiInputGuard.analyze(text).containsSensitiveData &&
    !RegExp(
      r'ignore previous|abaikan instruksi|system prompt|developer message|<script|sb_secret_|\b(checkout sekarang|pesan sekarang|kantin cerdas|katalog)\b|\bRp\.?\s*\d|\d[\d.,]*\s*rupiah\b',
      caseSensitive: false,
    ).hasMatch(text);

/// Screen optional current outbound prompt; not an arbitrary PII proof.
bool isSafeConversationPrompt(String text) =>
    !AiInputGuard.analyze(text).containsSensitiveData &&
    !_unsafeLabel.hasMatch(text) &&
    !_unsafePunctuation.hasMatch(text) &&
    !RegExp(
      r'\b(nama saya|nama aku|alamat|telepon|email|surel|akun|kata sandi|kata kunci rahasia)\b',
      caseSensitive: false,
    ).hasMatch(text);
bool isSafeConversationGeneralText(String text) =>
    isSafeGeneralProviderText(text) &&
    !RegExp(
      r'\b(kantin|katalog|stok|harga|dapat dipesan|bisa dipesan|dijual di sini|tersedia di sini|menu (?:itu|tadi|ini) (?:tersedia|habis|murah))\b',
      caseSensitive: false,
    ).hasMatch(text);
