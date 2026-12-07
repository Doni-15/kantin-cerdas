import 'dart:convert';

import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_observability.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/bow_wow_budget_calculator.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/bow_wow_tool_definitions.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_errors.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_store.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_tool_contracts.dart';

final _uuidPattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);
final _controlCharsPattern = RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]');

/// Secure Tool Execution Gateway for Bow Wow (Sections 11, 12, 15, REV-003, REV-007).
///
/// Architectural security invariants:
/// - Receives ONLY [AiRetrievalStore] (backed by `ai_reader`-owned read-only RPCs).
///   Has ZERO reference to privileged [AiStore] (conversations/quota/accounting).
/// - Enforces strict tool allowlist, strict parameter typing/bounds, duplicate-call
///   protection, bounded sanitized outputs, and safe non-leaking error envelopes.
class BowWowToolGateway {
  BowWowToolGateway({
    required AiRetrievalStore retrievalStore,
    AiObservabilityLogger? logger,
    DateTime Function()? clock,
  }) : _retrieval = retrievalStore,
       _calculator = BowWowBudgetCalculator(retrievalStore),
       _logger = logger ?? AiObservabilityLogger(enabled: false),
       _clock = clock ?? DateTime.now;

  static const int maxResultBytes = 24 * 1024;
  static const int maxDescriptionChars = 300;
  static const Duration rpcTimeout = Duration(seconds: 6);

  final AiRetrievalStore _retrieval;
  final BowWowBudgetCalculator _calculator;
  final AiObservabilityLogger _logger;
  final DateTime Function() _clock;

  Future<AiToolExecutionResult> execute(
    AiToolCall call, {
    String? requestId,
    Set<String>? seenCallSignatures,
  }) async {
    final watch = Stopwatch()..start();
    final name = call.name.trim();

    if (!BowWowToolNames.allowlist.contains(name)) {
      watch.stop();
      _logger.recordEvent(
        'ai.tool.rejected_unauthorized',
        requestId: requestId,
        level: 'warning',
        fields: {'tool_name': name},
      );
      return AiToolExecutionResult(
        name: name.isEmpty ? 'unknown' : name,
        isError: true,
        errorCode: 'UNAUTHORIZED_TOOL',
        durationMs: watch.elapsedMilliseconds,
        response: const {
          'ok': false,
          'error_code': 'UNAUTHORIZED_TOOL',
          'error_message': 'Tool tidak terdaftar atau tidak diizinkan.',
        },
      );
    }

    // Prevent identical duplicate tool calls within a single orchestration turn.
    final signature = '$name:${jsonEncode(_canonicalize(call.args))}';
    if (seenCallSignatures != null && !seenCallSignatures.add(signature)) {
      watch.stop();
      return AiToolExecutionResult(
        name: name,
        isError: true,
        errorCode: 'DUPLICATE_TOOL_CALL',
        durationMs: watch.elapsedMilliseconds,
        response: const {
          'ok': false,
          'error_code': 'DUPLICATE_TOOL_CALL',
          'error_message':
              'Pemanggilan tool yang sama dengan parameter identik sudah dilakukan pada giliran ini. Gunakan hasil sebelumnya atau ubah parameter.',
        },
      );
    }

    try {
      final Map<String, Object?> payload = switch (name) {
        BowWowToolNames.queryMenuItems => await _runQueryMenuItems(call.args),
        BowWowToolNames.queryStalls => await _runQueryStalls(call.args),
        BowWowToolNames.getMenuItemsByIds => await _runGetMenusByIds(call.args),
        BowWowToolNames.aggregateCatalog => await _runAggregateCatalog(
          call.args,
        ),
        BowWowToolNames.calculateBudget => await _calculator
            .execute(call.args)
            .timeout(rpcTimeout),
        BowWowToolNames.getAppInfo => _runGetAppInfo(call.args),
        _ => throw const FormatException('Tool tidak diizinkan.'),
      };
      watch.stop();
      final sanitized = _boundAndSanitizeResult(payload);
      _logger.recordEvent(
        'ai.tool.executed',
        requestId: requestId,
        fields: {
          'tool_name': name,
          'duration_ms': watch.elapsedMilliseconds,
          'ok': true,
        },
      );
      return AiToolExecutionResult(
        name: name,
        isError: false,
        durationMs: watch.elapsedMilliseconds,
        response: {'ok': true, 'data': sanitized},
      );
    } on FormatException catch (err) {
      watch.stop();
      _logger.recordEvent(
        'ai.tool.invalid_arguments',
        requestId: requestId,
        level: 'warning',
        fields: {
          'tool_name': name,
          'duration_ms': watch.elapsedMilliseconds,
        },
      );
      return AiToolExecutionResult(
        name: name,
        isError: true,
        errorCode: 'INVALID_TOOL_ARGUMENTS',
        durationMs: watch.elapsedMilliseconds,
        response: {
          'ok': false,
          'error_code': 'INVALID_TOOL_ARGUMENTS',
          'error_message': err.message,
        },
      );
    } on AiFailure catch (err) {
      watch.stop();
      final isInput = err.code == AiFailureCode.invalidInput;
      _logger.recordEvent(
        'ai.tool.failed',
        requestId: requestId,
        level: 'warning',
        fields: {
          'tool_name': name,
          'duration_ms': watch.elapsedMilliseconds,
          'failure_code': err.code.name,
        },
      );
      return AiToolExecutionResult(
        name: name,
        isError: true,
        errorCode: isInput ? 'INVALID_TOOL_ARGUMENTS' : 'RETRIEVAL_UNAVAILABLE',
        durationMs: watch.elapsedMilliseconds,
        response: {
          'ok': false,
          'error_code': isInput
              ? 'INVALID_TOOL_ARGUMENTS'
              : 'RETRIEVAL_UNAVAILABLE',
          'error_message': isInput
              ? 'Parameter pencarian tidak valid.'
              : 'Pengambilan data katalog gagal sementara. Jangan mengarang fakta katalog.',
        },
      );
    } catch (_) {
      watch.stop();
      _logger.recordEvent(
        'ai.tool.failed',
        requestId: requestId,
        level: 'warning',
        fields: {
          'tool_name': name,
          'duration_ms': watch.elapsedMilliseconds,
          'failure_code': 'unexpected',
        },
      );
      return AiToolExecutionResult(
        name: name,
        isError: true,
        errorCode: 'RETRIEVAL_UNAVAILABLE',
        durationMs: watch.elapsedMilliseconds,
        response: const {
          'ok': false,
          'error_code': 'RETRIEVAL_UNAVAILABLE',
          'error_message':
              'Pengambilan data katalog gagal sementara. Jangan mengarang fakta katalog.',
        },
      );
    }
  }

  Future<Map<String, Object?>> _runQueryMenuItems(Map<String, Object?> args) {
    final minPrice = _optInt(args['min_price'], min: 0, max: 1000000000);
    final maxPrice = _optInt(args['max_price'], min: 0, max: 1000000000);
    if (minPrice != null && maxPrice != null && minPrice > maxPrice) {
      throw const FormatException(
        'min_price tidak boleh lebih besar dari max_price.',
      );
    }
    final input = AiMenuQueryInput(
      searchText: _optString(args['search_text'], maxLen: 200),
      searchMode: _optEnum(
        args['search_mode'],
        const {'all_tokens', 'any_token'},
        defaultValue: 'all_tokens',
      ),
      excludeTerms: _optStringList(
        args['exclude_terms'],
        maxItems: 10,
        maxItemLen: 60,
      ),
      stallId: _optUuid(args['stall_id']),
      stallName: _optString(args['stall_name'], maxLen: 120),
      excludeStallIds: _optUuidList(args['exclude_stall_ids'], maxItems: 20),
      excludeStallNames: _optStringList(
        args['exclude_stall_names'],
        maxItems: 10,
        maxItemLen: 120,
      ),
      category: _optString(args['category'], maxLen: 80),
      excludeCategories: _optStringList(
        args['exclude_categories'],
        maxItems: 10,
        maxItemLen: 80,
      ),
      campus: _optString(args['campus'], maxLen: 120),
      block: _optString(args['block'], maxLen: 60),
      minPrice: minPrice,
      maxPrice: maxPrice,
      maxWaitMinutes: _optInt(args['max_wait_minutes'], min: 0, max: 240),
      availability: _optEnum(
        args['availability'],
        const {'orderable_only', 'all', 'unavailable_only'},
        defaultValue: 'orderable_only',
      ),
      sortBy: _optEnum(
        args['sort_by'],
        const {'price_asc', 'price_desc', 'name_asc', 'wait_minutes_asc'},
        defaultValue: 'price_asc',
      ),
      limit: _optInt(args['limit'], min: 1, max: 50) ?? 20,
      offset: _optInt(args['offset'], min: 0, max: 500) ?? 0,
    );
    return _retrieval.queryMenuItems(input).timeout(rpcTimeout);
  }

  Future<Map<String, Object?>> _runQueryStalls(Map<String, Object?> args) {
    final input = AiStallQueryInput(
      searchText: _optString(args['search_text'], maxLen: 200),
      campus: _optString(args['campus'], maxLen: 120),
      block: _optString(args['block'], maxLen: 60),
      isOpen: _optBool(args['is_open']),
      acceptingOrdersOnly: _optBool(args['accepting_orders_only']),
      includeSchedules: _optBool(args['include_schedules']) ?? false,
      includeCategories: _optBool(args['include_categories']) ?? false,
      sortBy: _optEnum(
        args['sort_by'],
        const {'name_asc', 'wait_minutes_asc', 'menu_count_desc'},
        defaultValue: 'name_asc',
      ),
      limit: _optInt(args['limit'], min: 1, max: 50) ?? 20,
      offset: _optInt(args['offset'], min: 0, max: 500) ?? 0,
    );
    return _retrieval.queryStalls(input).timeout(rpcTimeout);
  }

  Future<Map<String, Object?>> _runGetMenusByIds(Map<String, Object?> args) {
    final ids = _optUuidList(args['menu_ids'], maxItems: 25);
    if (ids.isEmpty) {
      throw const FormatException(
        'menu_ids wajib berisi minimal 1 dan maksimal 25 UUID valid.',
      );
    }
    return _retrieval.getMenuItemsByIds(ids).timeout(rpcTimeout);
  }

  Future<Map<String, Object?>> _runAggregateCatalog(
    Map<String, Object?> args,
  ) {
    final entity = _optEnum(
      args['entity'],
      const {'menu_items', 'stalls'},
      defaultValue: '',
    );
    if (entity.isEmpty) {
      throw const FormatException('entity wajib bernilai menu_items atau stalls.');
    }
    final minPrice = _optInt(args['min_price'], min: 0, max: 1000000000);
    final maxPrice = _optInt(args['max_price'], min: 0, max: 1000000000);
    if (minPrice != null && maxPrice != null && minPrice > maxPrice) {
      throw const FormatException(
        'min_price tidak boleh lebih besar dari max_price.',
      );
    }
    final input = AiAggregateCatalogInput(
      entity: entity,
      groupBy: _optEnum(
        args['group_by'],
        const {'none', 'stall', 'category', 'campus', 'block', 'availability'},
        defaultValue: 'none',
      ),
      availability: _optEnum(
        args['availability'],
        const {'all', 'orderable_only', 'unavailable_only'},
        defaultValue: 'all',
      ),
      stallId: _optUuid(args['stall_id']),
      stallName: _optString(args['stall_name'], maxLen: 120),
      category: _optString(args['category'], maxLen: 80),
      campus: _optString(args['campus'], maxLen: 120),
      block: _optString(args['block'], maxLen: 60),
      minPrice: minPrice,
      maxPrice: maxPrice,
      searchText: _optString(args['search_text'], maxLen: 200),
      excludeTerms: _optStringList(
        args['exclude_terms'],
        maxItems: 10,
        maxItemLen: 60,
      ),
      isOpen: _optBool(args['is_open']),
      limit: _optInt(args['limit'], min: 1, max: 50) ?? 30,
    );
    return _retrieval.aggregateCatalog(input).timeout(rpcTimeout);
  }

  Map<String, Object?> _runGetAppInfo(Map<String, Object?> args) {
    final topic = _optEnum(
      args['topic'],
      const {
        'overview',
        'ordering_flow',
        'assistant_capabilities',
        'current_time',
      },
      defaultValue: '',
    );
    if (topic.isEmpty) {
      throw const FormatException('topic get_app_info tidak valid.');
    }
    final jakartaNow = _clock().toUtc().add(const Duration(hours: 7));
    const dayNames = <int, String>{
      1: 'Senin',
      2: 'Selasa',
      3: 'Rabu',
      4: 'Kamis',
      5: 'Jumat',
      6: 'Sabtu',
      7: 'Minggu',
    };
    final dateStr =
        '${jakartaNow.year.toString().padLeft(4, '0')}-'
        '${jakartaNow.month.toString().padLeft(2, '0')}-'
        '${jakartaNow.day.toString().padLeft(2, '0')}';
    final timeStr =
        '${jakartaNow.hour.toString().padLeft(2, '0')}:'
        '${jakartaNow.minute.toString().padLeft(2, '0')}';

    return switch (topic) {
      'current_time' => {
        'topic': 'current_time',
        'timezone': 'Asia/Jakarta',
        'jakarta_date': dateStr,
        'jakarta_time_wib': '$timeStr WIB',
        'iso_day_of_week': jakartaNow.weekday,
        'day_name_id': dayNames[jakartaNow.weekday] ?? '',
      },
      'overview' => {
        'topic': 'overview',
        'app_name': 'Kantin Cerdas',
        'description':
            'Aplikasi pemesanan makanan kantin kampus: pengguna melihat daftar kantin dan menu, memesan dari satu kantin per checkout, memantau status pesanan, lalu mengambil pesanan dan membayar secara tunai saat pengambilan.',
        'payment_method': 'Tunai saat pengambilan (cash on pickup)',
      },
      'ordering_flow' => {
        'topic': 'ordering_flow',
        'steps': const [
          'Buka menu atau kantin (termasuk lewat tombol Lihat Detail pada kartu rekomendasi Bow Wow).',
          'Tambahkan item ke keranjang (satu keranjang/checkout untuk satu kantin).',
          'Atur jumlah dan catatan di Keranjang, lalu lakukan Checkout secara manual.',
          'Pantau status pesanan di tab Pesanan, lalu ambil dan bayar tunai di kantin.',
        ],
        'assistant_can_order': false,
      },
      'assistant_capabilities' => {
        'topic': 'assistant_capabilities',
        'assistant_name': 'Bow Wow',
        'underlying_provider': 'Google Gemini',
        'capabilities': const [
          'Membantu eksplorasi menu, harga, ketersediaan, jadwal, dan informasi kantin Kantin Cerdas secara real-time.',
          'Membandingkan pilihan, menghitung total belanja dan sisa budget secara akurat.',
          'Menjawab pertanyaan kuliner umum serta percakapan natural lintas bahasa.',
        ],
        'limitations': const [
          'Read-only: tidak dapat mengubah keranjang, membuat/membatalkan pesanan, atau memproses pembayaran.',
          'Tidak memiliki akses ke data pribadi pengguna, riwayat pesanan pribadi, akun, atau pembayaran.',
          'Tidak dapat menjamin alergen, kandungan bahan tersembunyi, kalori/nutrisi pasti, atau sertifikasi tanpa data terverifikasi dari pemilik kantin.',
        ],
      },
      _ => throw const FormatException('topic tidak valid.'),
    };
  }

  /// Sanitizes untrusted catalog text (strips control chars, bounds description length)
  /// and enforces a hard byte ceiling on tool output payloads returned to the LLM.
  Map<String, Object?> _boundAndSanitizeResult(Map<String, Object?> raw) {
    final cleaned = _sanitizeValue(raw, parentKey: null) as Map<String, Object?>;
    final encoded = utf8.encode(jsonEncode(cleaned));
    if (encoded.length <= maxResultBytes) {
      return cleaned;
    }
    // Trim `items` list safely while preserving aggregate/total metadata if oversized.
    final items = cleaned['items'];
    if (items is List && items.length > 5) {
      final shrunk = Map<String, Object?>.of(cleaned);
      var keep = items.length;
      while (keep > 1) {
        keep = (keep * 2) ~/ 3;
        shrunk['items'] = items.take(keep).toList();
        shrunk['payload_truncated'] = true;
        shrunk['returned_count'] = keep;
        shrunk['has_more'] = true;
        shrunk['is_exhaustive'] = false;
        if (utf8.encode(jsonEncode(shrunk)).length <= maxResultBytes) {
          return shrunk;
        }
      }
    }
    return {
      'payload_truncated': true,
      'note': 'Hasil terlalu besar; gunakan filter atau limit lebih kecil.',
    };
  }

  Object? _sanitizeValue(Object? value, {required String? parentKey}) {
    if (value == null || value is num || value is bool) return value;
    if (value is String) {
      var s = value.replaceAll(_controlCharsPattern, ' ').trim();
      if (parentKey == 'description' && s.length > maxDescriptionChars) {
        s = '${s.substring(0, maxDescriptionChars)}...';
      } else if (s.length > 500) {
        s = '${s.substring(0, 500)}...';
      }
      return s;
    }
    if (value is List) {
      return [
        for (final item in value) _sanitizeValue(item, parentKey: parentKey),
      ];
    }
    if (value is Map) {
      return <String, Object?>{
        for (final entry in value.entries)
          entry.key.toString(): _sanitizeValue(
            entry.value,
            parentKey: entry.key.toString(),
          ),
      };
    }
    return value.toString();
  }

  Object? _canonicalize(Object? value) {
    if (value is Map) {
      final keys = value.keys.map((k) => k.toString()).toList()..sort();
      return {for (final k in keys) k: _canonicalize(value[k])};
    }
    if (value is List) {
      return [for (final item in value) _canonicalize(item)];
    }
    return value;
  }

  String? _optString(Object? raw, {required int maxLen}) {
    if (raw == null) return null;
    if (raw is! String) throw const FormatException('Nilai teks tidak valid.');
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.length > maxLen) {
      throw FormatException('Panjang teks maksimal $maxLen karakter.');
    }
    return trimmed;
  }

  String _optEnum(
    Object? raw,
    Set<String> allowed, {
    required String defaultValue,
  }) {
    if (raw == null) return defaultValue;
    if (raw is! String) throw const FormatException('Nilai enum tidak valid.');
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return defaultValue;
    if (!allowed.contains(trimmed)) {
      throw FormatException('Nilai tidak valid: $trimmed.');
    }
    return trimmed;
  }

  int? _optInt(Object? raw, {required int min, required int max}) {
    if (raw == null) return null;
    final int value;
    if (raw is int) {
      value = raw;
    } else if (raw is num && raw == raw.roundToDouble()) {
      value = raw.toInt();
    } else {
      throw const FormatException('Nilai harus berupa bilangan bulat.');
    }
    if (value < min || value > max) {
      throw FormatException('Nilai harus berada dalam rentang $min..$max.');
    }
    return value;
  }

  bool? _optBool(Object? raw) {
    if (raw == null) return null;
    if (raw is bool) return raw;
    throw const FormatException('Nilai harus berupa boolean.');
  }

  String? _optUuid(Object? raw) {
    final s = _optString(raw, maxLen: 64);
    if (s == null) return null;
    if (!_uuidPattern.hasMatch(s)) {
      throw const FormatException('Format UUID tidak valid.');
    }
    return s.toLowerCase();
  }

  List<String> _optStringList(
    Object? raw, {
    required int maxItems,
    required int maxItemLen,
  }) {
    if (raw == null) return const [];
    if (raw is! List) throw const FormatException('Nilai harus berupa array.');
    if (raw.length > maxItems) {
      throw FormatException('Maksimal $maxItems elemen pada array.');
    }
    final out = <String>[];
    for (final entry in raw) {
      final s = _optString(entry, maxLen: maxItemLen);
      if (s != null) out.add(s);
    }
    return out;
  }

  List<String> _optUuidList(Object? raw, {required int maxItems}) {
    if (raw == null) return const [];
    if (raw is! List) throw const FormatException('Nilai harus berupa array UUID.');
    if (raw.length > maxItems) {
      throw FormatException('Maksimal $maxItems UUID.');
    }
    final out = <String>[];
    final seen = <String>{};
    for (final entry in raw) {
      final id = _optUuid(entry);
      if (id == null) {
        throw const FormatException('Elemen array harus berupa UUID valid.');
      }
      if (seen.add(id)) out.add(id);
    }
    return out;
  }
}
