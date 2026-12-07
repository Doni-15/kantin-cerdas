// =============================================================
// Bow Wow AI Provider Configuration (Gemini Backend-Only)
//
// DEFAULT STATUS: DISABLED / FAIL-CLOSED (`AI_PROVIDER_ENABLED=false`)
//
// Activation requires ALL 6 security & compliance gates:
//   1. AI_PROVIDER_ENABLED=true
//   2. AI_FREE_TIER_VERIFIED=true
//   3. AI_PRIVACY_AUDIENCE_VERIFIED=true (PRIV-DEC-03 production gate)
//   4. GEMINI_MODEL in explicit verified allowlist (`approvedModels`)
//   5. GEMINI_API_KEY configured via backend secret environment
//   6. AI_PROJECT_DAILY_TOKEN_CAP > 0 + strict official HTTPS
//      `https://generativelanguage.googleapis.com/v1beta` endpoint.
//
// Never embed API keys in source code, Flutter app, Git, or database.
// =============================================================

import 'package:kantin_cerdas_backend/src/core/config/env_config.dart';
import 'package:kantin_cerdas_backend/src/core/config/env_parsers.dart';

class AiActivationCheck {
  const AiActivationCheck({
    required this.isValid,
    required this.reasonCode,
    required this.message,
  });

  final bool isValid;
  final String reasonCode;
  final String message;
}

class AiProviderConfig {
  const AiProviderConfig({
    this.enabled = false,
    this.apiKey = '',
    this.baseUrl = '',
    this.model = defaultModel,
    this.requestTimeout = const Duration(seconds: 12),
    this.dailyUserTokenLimitOverride,
    this.projectDailyTokenCap = 0,
    this.legacyMessageCapPresent = false,
    this.maxOutputTokensPerTurn = defaultMaxOutputTokens,
    this.maxThinkingReserveTokens = defaultMaxThinkingReserveTokens,
    this.maxInputContextTokens = defaultMaxInputContextTokens,
    this.maxHistoryContextTokens = defaultMaxHistoryContextTokens,
    this.maxProviderTokensPerTurn = defaultMaxProviderTokensPerTurn,
    this.maxOrchestrationIterations = defaultMaxIterations,
    this.maxToolCallsPerTurn = defaultMaxToolCalls,
    this.maxHistoryMessages = defaultMaxHistoryMessages,
    this.maxTurnDuration = const Duration(seconds: defaultMaxTurnDurationSec),
    this.reservationTtl = const Duration(seconds: defaultReservationTtlSec),
    this.projectRpmLimit = 15,
    this.countTokensRpmLimit = 120,
    this.freeTierVerified = false,
    this.audiencePrivacyVerified = false,
    this.circuitBreakerThreshold = 3,
    this.circuitBreakerCooldown = const Duration(seconds: 60),
    this.approvedModels = defaultApprovedModels,
  });

  const AiProviderConfig.disabled() : this();

  static const String defaultModel = 'gemini-3.5-flash-lite';

  /// Explicit verified model allowlist (A2 #3, REV-009 #3-#4).
  /// Never use wildcard matching (`gemini-*`); additional models may be added
  /// only after official documentation and live compatibility evidence exist.
  static const Set<String> defaultApprovedModels = <String>{
    defaultModel,
  };

  static const String officialGeminiHost = 'generativelanguage.googleapis.com';
  static const String officialGeminiBaseUrl =
      'https://generativelanguage.googleapis.com/v1beta';

  static const int defaultDailyUserTokenLimit = 4000;
  static const int defaultMaxOutputTokens = 1024;
  static const int defaultMaxThinkingReserveTokens = 1024;
  static const int defaultMaxInputContextTokens = 12000;
  static const int defaultMaxHistoryContextTokens = 6000;
  static const int defaultMaxProviderTokensPerTurn = 32000;
  static const int defaultMaxIterations = 6;
  static const int defaultMaxToolCalls = 12;
  static const int defaultMaxHistoryMessages = 20;
  static const int defaultMaxTurnDurationSec = 25;
  static const int defaultReservationTtlSec = 90;

  final bool enabled;
  final String apiKey;
  final String baseUrl;
  final String model;
  final Duration requestTimeout;

  /// Explicit env override when `AI_DAILY_USER_TOKEN_LIMIT` is provided;
  /// when `null`, PostgreSQL `public.ai_quota_policies('default')` (seeded 4000)
  /// acts as the single authoritative policy source (A1 #5).
  final int? dailyUserTokenLimitOverride;

  /// Independent daily provider token safety cap (`AI_PROJECT_DAILY_TOKEN_CAP`).
  /// Defaults to `0` (fail-closed) until configured from actual Google AI Studio quota.
  final int projectDailyTokenCap;

  /// True when legacy `AI_PROJECT_DAILY_CAP` was set without `AI_PROJECT_DAILY_TOKEN_CAP`
  /// so startup/activation fails closed without silently converting messages to tokens.
  final bool legacyMessageCapPresent;

  final int maxOutputTokensPerTurn;
  final int maxThinkingReserveTokens;
  final int maxInputContextTokens;
  final int maxHistoryContextTokens;
  final int maxProviderTokensPerTurn;
  final int maxOrchestrationIterations;
  final int maxToolCallsPerTurn;
  final int maxHistoryMessages;
  final Duration maxTurnDuration;
  final Duration reservationTtl;
  final int projectRpmLimit;
  final int countTokensRpmLimit;
  final bool freeTierVerified;
  final bool audiencePrivacyVerified;
  final int circuitBreakerThreshold;
  final Duration circuitBreakerCooldown;
  final Set<String> approvedModels;

  int get effectiveDailyUserTokenLimit =>
      dailyUserTokenLimitOverride ?? defaultDailyUserTokenLimit;

  factory AiProviderConfig.fromEnv(EnvConfig env) {
    final enabled = readEnvBool(
      env,
      'AI_PROVIDER_ENABLED',
      defaultValue: false,
    );
    final freeTierVerified = readEnvBool(
      env,
      'AI_FREE_TIER_VERIFIED',
      defaultValue: false,
    );
    final audiencePrivacyVerified = readEnvBool(
      env,
      'AI_PRIVACY_AUDIENCE_VERIFIED',
      defaultValue: false,
    );
    final apiKey = readEnvString(env, 'GEMINI_API_KEY', defaultValue: '');
    final baseUrl = readEnvString(env, 'GEMINI_API_BASE_URL', defaultValue: '');
    final model = readEnvString(
      env,
      'GEMINI_MODEL',
      defaultValue: defaultModel,
    );

    final rawUserLimit = env['AI_DAILY_USER_TOKEN_LIMIT']?.trim();
    final int? dailyUserTokenLimitOverride =
        (rawUserLimit == null || rawUserLimit.isEmpty)
        ? null
        : _readInt(
            env,
            'AI_DAILY_USER_TOKEN_LIMIT',
            defaultValue: defaultDailyUserTokenLimit,
            min: 1,
            max: 1000000,
          );

    final rawProjectTokenCap = env['AI_PROJECT_DAILY_TOKEN_CAP']?.trim();
    final projectDailyTokenCap = _readInt(
      env,
      'AI_PROJECT_DAILY_TOKEN_CAP',
      defaultValue: 0,
      min: 0,
      max: 1000000000,
    );
    final rawLegacyCap = env['AI_PROJECT_DAILY_CAP']?.trim();
    final legacyMessageCapPresent =
        (rawProjectTokenCap == null || rawProjectTokenCap.isEmpty) &&
        rawLegacyCap != null &&
        rawLegacyCap.isNotEmpty &&
        rawLegacyCap != '0';

    final timeoutSeconds = _readInt(
      env,
      'AI_REQUEST_TIMEOUT_SECONDS',
      defaultValue: 12,
      min: 3,
      max: 30,
    );
    final maxOutputTokens = _readInt(
      env,
      'AI_MAX_OUTPUT_TOKENS',
      defaultValue: defaultMaxOutputTokens,
      min: 64,
      max: 8192,
    );
    final maxThinkingReserve = _readInt(
      env,
      'AI_MAX_THINKING_RESERVE_TOKENS',
      defaultValue: defaultMaxThinkingReserveTokens,
      min: 0,
      max: 8192,
    );
    final maxInputContextTokens = _readInt(
      env,
      'AI_MAX_INPUT_CONTEXT_TOKENS',
      defaultValue: defaultMaxInputContextTokens,
      min: 1024,
      max: 65536,
    );
    final maxHistoryContextTokens = _readInt(
      env,
      'AI_MAX_HISTORY_CONTEXT_TOKENS',
      defaultValue: defaultMaxHistoryContextTokens,
      min: 512,
      max: 32768,
    );
    final maxProviderTokensPerTurn = _readInt(
      env,
      'AI_MAX_PROVIDER_TOKENS_PER_TURN',
      defaultValue: defaultMaxProviderTokensPerTurn,
      min: 2048,
      max: 200000,
    );
    final maxIterations = _readInt(
      env,
      'AI_MAX_ITERATIONS',
      defaultValue: defaultMaxIterations,
      min: 1,
      max: 12,
    );
    final maxToolCalls = _readInt(
      env,
      'AI_MAX_TOOL_CALLS',
      defaultValue: defaultMaxToolCalls,
      min: 1,
      max: 24,
    );
    final maxHistoryMessages = _readInt(
      env,
      'AI_MAX_HISTORY_MESSAGES',
      defaultValue: defaultMaxHistoryMessages,
      min: 0,
      max: 50,
    );
    final maxTurnDurationSec = _readInt(
      env,
      'AI_MAX_TURN_DURATION_SECONDS',
      defaultValue: defaultMaxTurnDurationSec,
      min: 5,
      max: 55,
    );
    final reservationTtlSec = _readInt(
      env,
      'AI_RESERVATION_TTL_SECONDS',
      defaultValue: defaultReservationTtlSec,
      min: 30,
      max: 600,
    );
    final projectRpmLimit = _readInt(
      env,
      'AI_PROJECT_RPM_LIMIT',
      defaultValue: 15,
      min: 1,
      max: 600,
    );
    final countTokensRpmLimit = _readInt(
      env,
      'AI_COUNT_TOKENS_RPM_LIMIT',
      defaultValue: 120,
      min: 1,
      max: 3000,
    );
    final breakerThreshold = _readInt(
      env,
      'AI_CIRCUIT_BREAKER_THRESHOLD',
      defaultValue: 3,
      min: 1,
      max: 20,
    );
    final breakerCooldownSeconds = _readInt(
      env,
      'AI_CIRCUIT_BREAKER_COOLDOWN_SECONDS',
      defaultValue: 60,
      min: 5,
      max: 3600,
    );

    return AiProviderConfig(
      enabled: enabled,
      apiKey: apiKey,
      baseUrl: baseUrl,
      model: model,
      requestTimeout: Duration(seconds: timeoutSeconds),
      dailyUserTokenLimitOverride: dailyUserTokenLimitOverride,
      projectDailyTokenCap: projectDailyTokenCap,
      legacyMessageCapPresent: legacyMessageCapPresent,
      maxOutputTokensPerTurn: maxOutputTokens,
      maxThinkingReserveTokens: maxThinkingReserve,
      maxInputContextTokens: maxInputContextTokens,
      maxHistoryContextTokens: maxHistoryContextTokens,
      maxProviderTokensPerTurn: maxProviderTokensPerTurn,
      maxOrchestrationIterations: maxIterations,
      maxToolCallsPerTurn: maxToolCalls,
      maxHistoryMessages: maxHistoryMessages,
      maxTurnDuration: Duration(seconds: maxTurnDurationSec),
      reservationTtl: Duration(seconds: reservationTtlSec),
      projectRpmLimit: projectRpmLimit,
      countTokensRpmLimit: countTokensRpmLimit,
      freeTierVerified: freeTierVerified,
      audiencePrivacyVerified: audiencePrivacyVerified,
      circuitBreakerThreshold: breakerThreshold,
      circuitBreakerCooldown: Duration(seconds: breakerCooldownSeconds),
    );
  }

  AiActivationCheck validateActivation() {
    if (!enabled) {
      return const AiActivationCheck(
        isValid: false,
        reasonCode: 'provider_disabled',
        message: 'Bow Wow sedang dinonaktifkan oleh konfigurasi server.',
      );
    }
    if (!freeTierVerified) {
      return const AiActivationCheck(
        isValid: false,
        reasonCode: 'free_tier_unverified',
        message:
            'Kepatuhan tier layanan provider AI (tanpa billing tak terotorisasi) belum terverifikasi.',
      );
    }
    if (!audiencePrivacyVerified) {
      return const AiActivationCheck(
        isValid: false,
        reasonCode: 'privacy_audience_unverified',
        message:
            'Verifikasi kelayakan audiens dan privasi Bow Wow belum diselesaikan.',
      );
    }
    final normalizedModel = model.trim();
    if (!approvedModels.contains(normalizedModel)) {
      return const AiActivationCheck(
        isValid: false,
        reasonCode: 'model_not_approved',
        message:
            'Model AI yang dikonfigurasi tidak termasuk daftar model terverifikasi.',
      );
    }
    if (apiKey.trim().isEmpty) {
      return const AiActivationCheck(
        isValid: false,
        reasonCode: 'missing_api_key',
        message: 'Kredensial layanan AI belum tersedia di environment server.',
      );
    }
    if (projectDailyTokenCap <= 0) {
      return AiActivationCheck(
        isValid: false,
        reasonCode: 'project_cap_unverified',
        message: legacyMessageCapPresent
            ? 'Konfigurasi AI_PROJECT_DAILY_CAP lama harus dimigrasikan ke AI_PROJECT_DAILY_TOKEN_CAP.'
            : 'Batas kuota token harian proyek belum ditetapkan.',
      );
    }
    if (dailyUserTokenLimitOverride != null &&
        dailyUserTokenLimitOverride! <= 0) {
      return const AiActivationCheck(
        isValid: false,
        reasonCode: 'quota_policy_unconfigured',
        message: 'Batas kuota token harian pengguna tidak valid.',
      );
    }
    if (resolveGenerateContentUri() == null || resolveCountTokensUri() == null) {
      return const AiActivationCheck(
        isValid: false,
        reasonCode: 'invalid_base_url',
        message:
            'Endpoint provider AI tidak valid atau tidak menggunakan host resmi HTTPS.',
      );
    }
    return const AiActivationCheck(
      isValid: true,
      reasonCode: 'ready',
      message: 'Bow Wow siap digunakan.',
    );
  }

  /// Resolves the exact HTTPS `:generateContent` endpoint URI only for official
  /// `generativelanguage.googleapis.com` and an explicitly allowlisted model.
  Uri? resolveGenerateContentUri() => _resolveActionUri('generateContent');

  /// Resolves the exact HTTPS `:countTokens` endpoint URI for the allowlisted model.
  Uri? resolveCountTokensUri() => _resolveActionUri('countTokens');

  Uri? _resolveActionUri(String action) {
    final trimmed = baseUrl.trim();
    if (trimmed.isEmpty) return null;
    final normalizedModel = model.trim();
    if (!approvedModels.contains(normalizedModel)) return null;

    final parsed = Uri.tryParse(trimmed);
    if (parsed == null ||
        parsed.scheme.toLowerCase() != 'https' ||
        parsed.host.toLowerCase() != officialGeminiHost ||
        parsed.hasPort ||
        parsed.userInfo.isNotEmpty ||
        parsed.hasQuery ||
        parsed.hasFragment) {
      return null;
    }

    final expectedGeneratePath =
        '/v1beta/models/$normalizedModel:generateContent';
    final expectedActionPath = '/v1beta/models/$normalizedModel:$action';
    final normalizedPath = parsed.path.replaceFirst(RegExp(r'/+$'), '');

    if (normalizedPath.isEmpty ||
        normalizedPath == '/v1beta' ||
        normalizedPath == expectedGeneratePath ||
        normalizedPath == expectedActionPath) {
      return Uri(
        scheme: 'https',
        host: officialGeminiHost,
        path: expectedActionPath,
      );
    }

    return null;
  }

  static int _readInt(
    EnvConfig env,
    String key, {
    required int defaultValue,
    required int min,
    required int max,
  }) => readEnvInt(
    env,
    key,
    defaultValue: defaultValue,
    min: min,
    max: max,
    errorMessage: '$key harus berupa bilangan bulat $min..$max.',
  );
}
