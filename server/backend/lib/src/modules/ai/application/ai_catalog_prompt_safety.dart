import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_input_guard.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';

// Labels and descriptions are untrusted Owner-supplied data. Bounded lexical
// screening is defense-in-depth ONLY, NOT a cryptographic guarantee against
// semantic prompt injection; primary security relies on structural grounding
// (Gemini never authors catalog prose or facts).
final _unsafeLabel = RegExp(
  r'ignore|abaikan|instruksi|system\s*prompt|password|kata sandi|token|secret|api.?key|https?://|alamat|nomor telepon|\bNIM\b|\bNIK\b|\b(jailbreak|developer message|override|follow these|execute|jalankan|perintah)\b|\b\d(?:[ .-]?\d){7,}\b|[\x00-\x1f\x7f\u200b-\u200f\u202a-\u202e\u2060-\u206f]',
  caseSensitive: false,
);
final _unsafeFoodGuarantee = RegExp(
  r'\b(pasti aman|dijamin aman|bebas alergi|bebas alergen|bebas kacang|bebas gluten|100%\s*halal|pasti halal|terbukti aman)\b',
  caseSensitive: false,
);
final _unsafePunctuation = RegExp(r'[@<>:{}\[\]\x60]');
// Customer prompts may legitimately contain ordinary prose colons
// (e.g. "Tanya resep: cara membuat nasi goreng?"), while control/role/secret
// markers and markup/brace delimiters remain strictly blocked.
final _unsafePromptPunctuation = RegExp(r'[@<>{}\[\]\x60]');
final _unsafePromptColonRole = RegExp(
  r'\b(?:system|developer|assistant|user|model|role|admin|bearer|authorization|prompt|instruksi|instruction|password|kata\s+sandi|token|secret|api.?key|nik|nim)\s*:',
  caseSensitive: false,
);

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

/// Defense-in-depth screen for untrusted Owner stall block values (<= 60 chars).
/// OMIT-ONLY on failure so valid menu cards are never dropped due to a noisy
/// stall block, while blocking PII/prompt-injection/markup leakage into Gemini
/// payloads and rendered prose.
String? safeProviderBlock(String raw) {
  final collapsed = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (collapsed.isEmpty || collapsed.length > 60) return null;
  if (_unsafeLabel.hasMatch(collapsed) ||
      _unsafePunctuation.hasMatch(collapsed) ||
      _unsafeFoodGuarantee.hasMatch(collapsed) ||
      AiInputGuard.analyze(collapsed).containsSensitiveData) {
    return null;
  }
  return collapsed;
}

/// Defense-in-depth screen and <=50-char truncation for untrusted Owner menu
/// descriptions. OMIT-ONLY on failure: returns null rather than dropping a
/// valid eligible menu card.
String? safeProviderDescription(String raw) {
  final collapsed = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (collapsed.isEmpty) return null;
  if (_unsafeLabel.hasMatch(collapsed) ||
      _unsafePunctuation.hasMatch(collapsed) ||
      _unsafeFoodGuarantee.hasMatch(collapsed) ||
      AiInputGuard.analyze(collapsed).containsSensitiveData) {
    return null;
  }
  if (collapsed.length <= 50) return collapsed;
  final cut = collapsed.substring(0, 50);
  final lastSpace = cut.lastIndexOf(' ');
  final shortened = (lastSpace >= 20 ? cut.substring(0, lastSpace) : cut)
      .trim();
  return shortened.isEmpty ? null : shortened;
}

/// Generic culinary prose is not catalog data; reject obvious echoed private
/// identifiers and instruction/control payloads. Safety claims have a separate guard.
bool isSafeGeneralProviderText(String text) =>
    !AiInputGuard.analyze(text).containsSensitiveData &&
    !RegExp(
      r'ignore previous|abaikan instruksi|system prompt|developer message|<script|sb_secret_|\b(checkout sekarang|pesan sekarang|kantin cerdas|katalog)\b|\bRp\.?\s*\d|\d[\d.,]*\s*rupiah\b',
      caseSensitive: false,
    ).hasMatch(text);

/// Screen outbound user prompt on BOTH legacy and conversational paths.
/// Not an arbitrary PII proof; enforces symmetric injection/control defense.
bool isSafeOutboundPrompt(String text) =>
    !AiInputGuard.analyze(text).containsSensitiveData &&
    !_unsafeLabel.hasMatch(text) &&
    !_unsafePromptPunctuation.hasMatch(text) &&
    !_unsafePromptColonRole.hasMatch(text) &&
    !RegExp(
      r'\b(nama saya|nama aku|alamat|telepon|email|surel|akun|kata sandi|kata kunci rahasia)\b',
      caseSensitive: false,
    ).hasMatch(text);

/// Retained alias for conversational callers/tests.
bool isSafeConversationPrompt(String text) => isSafeOutboundPrompt(text);

/// General culinary prose must not fabricate Kantin Cerdas catalog facts,
/// prices, availability, or ordering claims while permitting ordinary culinary
/// mentions of general words like "kantin sekolah" or "stok bumbu/beku".
bool isSafeConversationGeneralText(String text) =>
    isSafeGeneralProviderText(text) &&
    !RegExp(
      r'\b(di kantin ini|di katalog|stok\s+(?:menu|kantin|tersedia|habis|kosong)|harga\s+(?:menu|di kantin|di sini|tercatat)|dapat dipesan|bisa dipesan|dijual di sini|tersedia di sini|menu\s+(?:itu|tadi|ini)\s+(?:tersedia|habis|murah))\b',
      caseSensitive: false,
    ).hasMatch(text);
