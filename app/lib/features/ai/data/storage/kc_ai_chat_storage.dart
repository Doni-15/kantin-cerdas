import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:kantin_cerdas/core/storage/kc_storage_queue.dart';
import 'package:kantin_cerdas/features/ai/data/models/ai_chat_message.dart';

/// Snapshot riwayat chat Bow Wow lokal (display cache + active `conversationId`).
/// Tidak pernah menyimpan `verifiedQuota`, token autentikasi, atau rahasia.
class AiStoredChatHistory {
  const AiStoredChatHistory({
    this.conversationId,
    this.conversationTitle,
    this.messages = const <AiChatMessage>[],
  });

  final String? conversationId;
  final String? conversationTitle;
  final List<AiChatMessage> messages;

  bool get isEmpty =>
      (conversationId == null || conversationId!.isEmpty) && messages.isEmpty;
}

/// Kontrak penyimpanan lokal riwayat percakapan Bow Wow per akun & environment.
///
/// - Terisolasi berdasarkan `envOrigin` & `accountId` (`FINAL-005`).
/// - Maksimal 50 pesan, retensi 7 hari, batas ukuran payload dalam byte.
/// - Tidak menyimpan `verifiedQuota`, token autentikasi, atau rahasia apa pun.
/// - Operasi write dan clear diserialisasi agar pending write tidak pernah
///   menghidupkan kembali riwayat setelah logout / Hapus Riwayat (`FINAL-004`).
abstract interface class KcAiChatStorage {
  Future<AiStoredChatHistory> readHistory({
    required String envOrigin,
    required String accountId,
  });

  Future<void> writeHistory({
    required String envOrigin,
    required String accountId,
    String? conversationId,
    String? conversationTitle,
    required List<AiChatMessage> messages,
  });

  Future<List<AiChatMessage>> readMessages({
    required String envOrigin,
    required String accountId,
  });

  Future<void> writeMessages({
    required String envOrigin,
    required String accountId,
    String? conversationId,
    required List<AiChatMessage> messages,
  });

  Future<void> clearConversationIfMatches({
    required String envOrigin,
    required String accountId,
    required String conversationId,
  });

  Future<void> clearAccount({
    required String envOrigin,
    required String accountId,
  });
}

/// Implementasi penyimpanan memori untuk pengujian deterministik dan fallback aman.
class InMemoryKcAiChatStorage implements KcAiChatStorage {
  InMemoryKcAiChatStorage({DateTime Function()? clock})
    : _clock = clock ?? _defaultClock;

  static DateTime _defaultClock() => DateTime.now().toUtc();

  final DateTime Function() _clock;
  final Map<String, AiStoredChatHistory> _store =
      <String, AiStoredChatHistory>{};

  String _key(String envOrigin, String accountId) =>
      '${envOrigin.trim()}|${accountId.trim()}';

  @override
  Future<AiStoredChatHistory> readHistory({
    required String envOrigin,
    required String accountId,
  }) async {
    final key = _key(envOrigin, accountId);
    final saved = _store[key];
    if (saved == null) return const AiStoredChatHistory();
    final pruned = _pruneMessages(saved.messages, _clock().toUtc());
    if (pruned.isEmpty) {
      _store.remove(key);
      return const AiStoredChatHistory();
    }
    return AiStoredChatHistory(
      conversationId: saved.conversationId,
      conversationTitle: saved.conversationTitle,
      messages: pruned,
    );
  }

  @override
  Future<void> writeHistory({
    required String envOrigin,
    required String accountId,
    String? conversationId,
    String? conversationTitle,
    required List<AiChatMessage> messages,
  }) async {
    final pruned = _pruneMessages(messages, _clock().toUtc());
    if (pruned.isEmpty) {
      _store.remove(_key(envOrigin, accountId));
      return;
    }
    final cleanConvId = conversationId?.trim();
    final cleanTitle = conversationTitle?.trim();
    _store[_key(envOrigin, accountId)] = AiStoredChatHistory(
      conversationId: (cleanConvId == null || cleanConvId.isEmpty)
          ? null
          : cleanConvId,
      conversationTitle: (cleanTitle == null || cleanTitle.isEmpty)
          ? null
          : cleanTitle,
      messages: List<AiChatMessage>.unmodifiable(pruned),
    );
  }

  @override
  Future<List<AiChatMessage>> readMessages({
    required String envOrigin,
    required String accountId,
  }) async =>
      (await readHistory(envOrigin: envOrigin, accountId: accountId)).messages;

  @override
  Future<void> writeMessages({
    required String envOrigin,
    required String accountId,
    String? conversationId,
    required List<AiChatMessage> messages,
  }) => writeHistory(
    envOrigin: envOrigin,
    accountId: accountId,
    conversationId: conversationId,
    messages: messages,
  );

  @override
  Future<void> clearConversationIfMatches({
    required String envOrigin,
    required String accountId,
    required String conversationId,
  }) async {
    final key = _key(envOrigin, accountId);
    final saved = _store[key];
    if (saved != null && saved.conversationId == conversationId.trim()) {
      _store.remove(key);
    }
  }

  @override
  Future<void> clearAccount({
    required String envOrigin,
    required String accountId,
  }) async {
    _store.remove(_key(envOrigin, accountId));
  }
}

/// Penyimpanan terenkripsi riwayat chat Bow Wow per akun melalui `FlutterSecureStorage`.
class SecureKcAiChatStorage implements KcAiChatStorage {
  SecureKcAiChatStorage({
    FlutterSecureStorage? storage,
    DateTime Function()? clock,
  }) : _storage = storage ?? const FlutterSecureStorage(),
       _clock = clock ?? _defaultClock;

  static DateTime _defaultClock() => DateTime.now().toUtc();

  /// Schema v2 untuk Bow Wow (mengisolasi dari cache legacy v1 secara bersih).
  static const int schemaVersion = 2;
  static const int maxMessages = 50;
  static const Duration retention = Duration(days: 7);
  static const int maxPayloadBytes = 48 * 1024;

  final FlutterSecureStorage _storage;
  final DateTime Function() _clock;
  static final _queue = KcStorageQueue();
  final _fallback = InMemoryKcAiChatStorage();

  static String storageKeyFor({
    required String envOrigin,
    required String accountId,
    int version = schemaVersion,
  }) {
    final envDigest = sha256
        .convert(utf8.encode(envOrigin.trim().toLowerCase()))
        .toString()
        .substring(0, 12);
    final accountDigest = sha256
        .convert(utf8.encode(accountId.trim()))
        .toString()
        .substring(0, 24);
    return 'kc_ai_chat_v${version}_${envDigest}_$accountDigest';
  }

  @override
  Future<AiStoredChatHistory> readHistory({
    required String envOrigin,
    required String accountId,
  }) async {
    if (accountId.trim().isEmpty) return const AiStoredChatHistory();
    final key = storageKeyFor(envOrigin: envOrigin, accountId: accountId);
    try {
      return await _queue.run(() async {
        try {
          final raw = await _storage.read(key: key);
          if (raw == null || raw.trim().isEmpty) {
            return const AiStoredChatHistory();
          }
          final decoded = jsonDecode(raw);
          if (decoded is! Map) {
            await _safeDelete(key);
            return const AiStoredChatHistory();
          }
          final map = Map<String, Object?>.from(decoded);
          if (map['version'] != schemaVersion || map['messages'] is! List) {
            await _safeDelete(key);
            return const AiStoredChatHistory();
          }
          final parsed = <AiChatMessage>[];
          for (final entry in map['messages']! as List) {
            if (entry is Map) {
              final msg = AiChatMessage.tryFromJson(
                Map<String, Object?>.from(entry),
              );
              if (msg != null) parsed.add(msg);
            }
          }
          final pruned = _pruneMessages(parsed, _clock().toUtc());
          if (pruned.isEmpty) {
            await _safeDelete(key);
            return const AiStoredChatHistory();
          }
          final convRaw = (map['conversation_id'] as String?)?.trim();
          final titleRaw = (map['conversation_title'] as String?)?.trim();
          return AiStoredChatHistory(
            conversationId: (convRaw == null || convRaw.isEmpty)
                ? null
                : convRaw,
            conversationTitle: (titleRaw == null || titleRaw.isEmpty)
                ? null
                : titleRaw,
            messages: pruned,
          );
        } on MissingPluginException {
          return _fallback.readHistory(
            envOrigin: envOrigin,
            accountId: accountId,
          );
        } on FormatException {
          await _safeDelete(key);
          return const AiStoredChatHistory();
        } on PlatformException {
          return const AiStoredChatHistory();
        }
      });
    } catch (_) {
      return const AiStoredChatHistory();
    }
  }

  @override
  Future<void> writeHistory({
    required String envOrigin,
    required String accountId,
    String? conversationId,
    String? conversationTitle,
    required List<AiChatMessage> messages,
  }) async {
    if (accountId.trim().isEmpty) return;
    final key = storageKeyFor(envOrigin: envOrigin, accountId: accountId);
    final now = _clock().toUtc();
    final pruned = _pruneMessages(messages, now);
    final cleanConvId = conversationId?.trim();
    final normalizedConvId = (cleanConvId == null || cleanConvId.isEmpty)
        ? null
        : cleanConvId;
    final cleanTitle = conversationTitle?.trim();
    final normalizedTitle = (cleanTitle == null || cleanTitle.isEmpty)
        ? null
        : cleanTitle;
    final encoded = _encodeWithinLimit(
      pruned,
      now,
      conversationId: normalizedConvId,
      conversationTitle: normalizedTitle,
    );
    try {
      await _queue.run(() async {
        try {
          if (encoded == null) {
            await _storage.delete(key: key);
          } else {
            await _storage.write(key: key, value: encoded);
          }
        } on MissingPluginException {
          await _fallback.writeHistory(
            envOrigin: envOrigin,
            accountId: accountId,
            conversationId: normalizedConvId,
            conversationTitle: normalizedTitle,
            messages: pruned,
          );
        } on PlatformException {
          // Kegagalan storage tidak boleh menyebabkan crash aplikasi.
        }
      });
    } catch (_) {
      // Abaikan kegagalan persistensi lokal non-fatal.
    }
  }

  @override
  Future<List<AiChatMessage>> readMessages({
    required String envOrigin,
    required String accountId,
  }) async =>
      (await readHistory(envOrigin: envOrigin, accountId: accountId)).messages;

  @override
  Future<void> writeMessages({
    required String envOrigin,
    required String accountId,
    String? conversationId,
    required List<AiChatMessage> messages,
  }) => writeHistory(
    envOrigin: envOrigin,
    accountId: accountId,
    conversationId: conversationId,
    messages: messages,
  );

  @override
  Future<void> clearConversationIfMatches({
    required String envOrigin,
    required String accountId,
    required String conversationId,
  }) async {
    final cleanAccount = accountId.trim();
    final cleanConv = conversationId.trim();
    if (cleanAccount.isEmpty || cleanConv.isEmpty) return;
    final key = storageKeyFor(envOrigin: envOrigin, accountId: cleanAccount);
    await _fallback.clearConversationIfMatches(
      envOrigin: envOrigin,
      accountId: cleanAccount,
      conversationId: cleanConv,
    );
    try {
      await _queue.run(() async {
        try {
          final raw = await _storage.read(key: key);
          if (raw == null || raw.trim().isEmpty) return;
          final decoded = jsonDecode(raw);
          if (decoded is Map &&
              (decoded['conversation_id'] as String?)?.trim() == cleanConv) {
            await _storage.delete(key: key);
          }
        } on MissingPluginException {
          // Memory fallback already handled.
        } on FormatException {
          await _safeDelete(key);
        } on PlatformException {
          // Best-effort cleanup.
        }
      });
    } catch (_) {
      // Best-effort cleanup.
    }
  }

  @override
  Future<void> clearAccount({
    required String envOrigin,
    required String accountId,
  }) async {
    if (accountId.trim().isEmpty) return;
    final keyV2 = storageKeyFor(
      envOrigin: envOrigin,
      accountId: accountId,
      version: schemaVersion,
    );
    final keyV1 = storageKeyFor(
      envOrigin: envOrigin,
      accountId: accountId,
      version: 1,
    );
    await _fallback.clearAccount(envOrigin: envOrigin, accountId: accountId);
    try {
      await _queue.run(() async {
        await _fallback.clearAccount(
          envOrigin: envOrigin,
          accountId: accountId,
        );
        await _safeDelete(keyV2);
        await _safeDelete(keyV1);
      }, finishCleanup: true);
    } catch (_) {
      // Best-effort cleanup; jangan crash proses logout.
    }
  }

  Future<void> _safeDelete(String key) async {
    try {
      await _storage.delete(key: key);
    } on MissingPluginException {
      // Memory-only fallback sudah dibersihkan.
    } on PlatformException {
      // Best-effort delete.
    }
  }

  String? _encodeWithinLimit(
    List<AiChatMessage> messages,
    DateTime now, {
    String? conversationId,
    String? conversationTitle,
  }) {
    if (messages.isEmpty) return null;
    final window = List<AiChatMessage>.of(messages);
    while (window.isNotEmpty) {
      final payload = jsonEncode(<String, Object?>{
        'version': schemaVersion,
        'updated_at': now.toUtc().toIso8601String(),
        'conversation_id': ?conversationId,
        'conversation_title': ?conversationTitle,
        'messages': [for (final m in window) m.toJson()],
      });
      if (utf8.encode(payload).length <= maxPayloadBytes) {
        return payload;
      }
      window.removeAt(0);
    }
    return null;
  }
}

/// Memangkas pesan kedaluwarsa berdasarkan server `expiresAt` (MC-004) serta
/// batas konservatif retensi lokal 7 hari saat `expiresAt` tidak tersedia.
List<AiChatMessage> _pruneMessages(
  List<AiChatMessage> messages,
  DateTime nowUtc,
) {
  final cutoff = nowUtc.subtract(SecureKcAiChatStorage.retention);
  final recent = messages.where((m) {
    if (m.isExpiredAt(nowUtc)) return false;
    return !m.createdAt.toUtc().isBefore(cutoff);
  }).toList();
  if (recent.length <= SecureKcAiChatStorage.maxMessages) {
    return recent;
  }
  return recent.sublist(recent.length - SecureKcAiChatStorage.maxMessages);
}

final kcAiChatStorageProvider = Provider<KcAiChatStorage>(
  (ref) => SecureKcAiChatStorage(),
);
