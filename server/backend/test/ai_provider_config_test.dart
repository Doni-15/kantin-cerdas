import 'package:kantin_cerdas_backend/src/core/config/env_config.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider_config.dart';
import 'package:test/test.dart';

void main() {
  Map<String, String> validEnabledEnv({
    Map<String, String> overrides = const {},
  }) {
    return {
      'AI_PROVIDER_ENABLED': 'true',
      'AI_FREE_TIER_VERIFIED': 'true',
      'AI_PRIVACY_AUDIENCE_VERIFIED': 'true',
      'GEMINI_API_KEY': 'synthetic-gemini-key-for-unit-test',
      'GEMINI_API_BASE_URL': 'https://generativelanguage.googleapis.com/v1beta',
      'GEMINI_MODEL': 'gemini-3.5-flash-lite',
      'AI_DAILY_USER_TOKEN_LIMIT': '4000',
      'AI_PROJECT_DAILY_TOKEN_CAP': '200000',
      'AI_PROJECT_RPM_LIMIT': '15',
      'AI_COUNT_TOKENS_RPM_LIMIT': '120',
      'AI_REQUEST_TIMEOUT_SECONDS': '12',
      'AI_CIRCUIT_BREAKER_THRESHOLD': '3',
      'AI_CIRCUIT_BREAKER_COOLDOWN_SECONDS': '60',
      ...overrides,
    };
  }

  group('AiProviderConfig defaults & parsing (A1, A2, FINAL-002)', () {
    test('uses fail-closed defaults when environment is empty', () {
      final cfg = AiProviderConfig.fromEnv(EnvConfig.fromMap(const {}));

      expect(cfg.enabled, isFalse);
      expect(cfg.freeTierVerified, isFalse);
      expect(cfg.audiencePrivacyVerified, isFalse);
      expect(cfg.apiKey, isEmpty);
      expect(cfg.baseUrl, isEmpty);
      expect(cfg.model, 'gemini-3.5-flash-lite');
      expect(cfg.dailyUserTokenLimitOverride, isNull);
      expect(cfg.effectiveDailyUserTokenLimit, 4000);
      expect(cfg.projectDailyTokenCap, 0);
      expect(cfg.maxOutputTokensPerTurn, 1024);
      expect(cfg.maxThinkingReserveTokens, 1024);
      expect(cfg.maxInputContextTokens, 12000);
      expect(cfg.maxHistoryContextTokens, 6000);
      expect(cfg.maxProviderTokensPerTurn, 32000);
      expect(cfg.maxOrchestrationIterations, 6);
      expect(cfg.maxToolCallsPerTurn, 12);
      expect(cfg.maxHistoryMessages, 20);
      expect(cfg.maxTurnDuration, const Duration(seconds: 25));
      expect(cfg.reservationTtl, const Duration(seconds: 90));
      expect(cfg.projectRpmLimit, 15);
      expect(cfg.countTokensRpmLimit, 120);
      expect(cfg.requestTimeout, const Duration(seconds: 12));

      final check = cfg.validateActivation();
      expect(check.isValid, isFalse);
      expect(check.reasonCode, 'provider_disabled');
    });

    test('rejects invalid booleans strictly', () {
      for (final key in [
        'AI_PROVIDER_ENABLED',
        'AI_FREE_TIER_VERIFIED',
        'AI_PRIVACY_AUDIENCE_VERIFIED',
      ]) {
        for (final invalid in ['1', '0', 'yes', 'on']) {
          expect(
            () => AiProviderConfig.fromEnv(EnvConfig.fromMap({key: invalid})),
            throwsFormatException,
            reason: '$key=$invalid must throw FormatException',
          );
        }
      }
    });

    test('enforces numeric boundaries for all Bow Wow limits and timers', () {
      final outOfRangeCases = <String, List<String>>{
        'AI_DAILY_USER_TOKEN_LIMIT': ['0', '1000001', '-1', 'abc'],
        'AI_PROJECT_DAILY_TOKEN_CAP': ['-1', '1000000001', 'abc'],
        'AI_MAX_OUTPUT_TOKENS': ['63', '8193', 'abc'],
        'AI_MAX_THINKING_RESERVE_TOKENS': ['-1', '8193', 'abc'],
        'AI_MAX_INPUT_CONTEXT_TOKENS': ['1023', '65537', 'abc'],
        'AI_MAX_HISTORY_CONTEXT_TOKENS': ['511', '32769', 'abc'],
        'AI_MAX_PROVIDER_TOKENS_PER_TURN': ['2047', '200001', 'abc'],
        'AI_MAX_ITERATIONS': ['0', '13', 'abc'],
        'AI_MAX_TOOL_CALLS': ['0', '25', 'abc'],
        'AI_MAX_HISTORY_MESSAGES': ['-1', '51', 'abc'],
        'AI_MAX_TURN_DURATION_SECONDS': ['4', '56', 'abc'],
        'AI_RESERVATION_TTL_SECONDS': ['29', '601', 'abc'],
        'AI_PROJECT_RPM_LIMIT': ['0', '601', 'abc'],
        'AI_COUNT_TOKENS_RPM_LIMIT': ['0', '3001', 'abc'],
        'AI_REQUEST_TIMEOUT_SECONDS': ['2', '31', 'abc'],
        'AI_CIRCUIT_BREAKER_THRESHOLD': ['0', '21', 'abc'],
        'AI_CIRCUIT_BREAKER_COOLDOWN_SECONDS': ['4', '3601', 'abc'],
      };

      for (final entry in outOfRangeCases.entries) {
        for (final bad in entry.value) {
          expect(
            () => AiProviderConfig.fromEnv(EnvConfig.fromMap({entry.key: bad})),
            throwsFormatException,
            reason: '${entry.key}=$bad must throw FormatException',
          );
        }
      }
    });

    test('fails closed when legacy AI_PROJECT_DAILY_CAP is set without AI_PROJECT_DAILY_TOKEN_CAP (A1)', () {
      final env = validEnabledEnv()
        ..remove('AI_PROJECT_DAILY_TOKEN_CAP')
        ..['AI_PROJECT_DAILY_CAP'] = '500';
      final cfg = AiProviderConfig.fromEnv(EnvConfig.fromMap(env));
      expect(cfg.legacyMessageCapPresent, isTrue);
      final check = cfg.validateActivation();
      expect(check.isValid, isFalse);
      expect(check.reasonCode, 'project_cap_unverified');
      expect(check.message, contains('AI_PROJECT_DAILY_TOKEN_CAP'));
    });
  });

  group('AiProviderConfig endpoint & explicit model allowlist (A2, REV-009)', () {
    test('resolves both :generateContent and :countTokens on official host', () {
      const expectedGenerate =
          'https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent';
      const expectedCount =
          'https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:countTokens';

      for (final base in [
        'https://generativelanguage.googleapis.com',
        'https://generativelanguage.googleapis.com/',
        'https://generativelanguage.googleapis.com/v1beta',
        'https://generativelanguage.googleapis.com/v1beta/',
        expectedGenerate,
      ]) {
        final cfg = AiProviderConfig.fromEnv(
          EnvConfig.fromMap(
            validEnabledEnv(overrides: {'GEMINI_API_BASE_URL': base}),
          ),
        );
        expect(
          cfg.resolveGenerateContentUri()?.toString(),
          expectedGenerate,
          reason: base,
        );
        expect(
          cfg.resolveCountTokensUri()?.toString(),
          expectedCount,
          reason: base,
        );
        expect(cfg.validateActivation().isValid, isTrue, reason: base);
      }
    });

    test('rejects non-official hosts, non-HTTPS, ports, userInfo, query, fragment, and invalid paths', () {
      for (final badUrl in [
        'http://generativelanguage.googleapis.com/v1beta',
        'https://generativelanguage.example.test/v1beta',
        'https://evil.googleapis.com/v1beta',
        'https://localhost/v1beta',
        'https://127.0.0.1/v1beta',
        'https://user:pass@generativelanguage.googleapis.com/v1beta',
        'https://generativelanguage.googleapis.com:8443/v1beta',
        'https://generativelanguage.googleapis.com/v1beta?key=secret',
        'https://generativelanguage.googleapis.com/v1beta#frag',
        'https://generativelanguage.googleapis.com/v1beta/models/other:generateContent',
        'https://generativelanguage.googleapis.com/v1beta/extra',
      ]) {
        final cfg = AiProviderConfig.fromEnv(
          EnvConfig.fromMap(
            validEnabledEnv(overrides: {'GEMINI_API_BASE_URL': badUrl}),
          ),
        );
        expect(cfg.resolveGenerateContentUri(), isNull, reason: badUrl);
        expect(cfg.resolveCountTokensUri(), isNull, reason: badUrl);
        final check = cfg.validateActivation();
        expect(check.isValid, isFalse, reason: badUrl);
        expect(check.reasonCode, 'invalid_base_url', reason: badUrl);
      }
    });

    test('enforces explicit verified model allowlist with zero wildcards and rejects deprecated/preview models (A2)', () {
      for (final disallowed in [
        'gemini-2.5-flash',
        'gemini-2.5-flash-lite',
        'gemini-2.0-flash',
        'gemini-3.5-flash-preview',
        'gemini-3.5-pro',
        'gemini-*',
        'gpt-4o-mini',
      ]) {
        final cfg = AiProviderConfig.fromEnv(
          EnvConfig.fromMap(
            validEnabledEnv(overrides: {'GEMINI_MODEL': disallowed}),
          ),
        );
        final check = cfg.validateActivation();
        expect(check.isValid, isFalse, reason: 'Model $disallowed must fail');
        expect(check.reasonCode, 'model_not_approved', reason: disallowed);
      }
      // Explicitly constructed empty model also fails closed
      const emptyModelCfg = AiProviderConfig(
        enabled: true,
        apiKey: 'synthetic',
        baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
        model: '',
        freeTierVerified: true,
        audiencePrivacyVerified: true,
        projectDailyTokenCap: 100000,
      );
      expect(emptyModelCfg.validateActivation().reasonCode, 'model_not_approved');
    });

    test('enforces every single one of the 6 activation gates independently', () {
      expect(
        AiProviderConfig.fromEnv(
          EnvConfig.fromMap(
            validEnabledEnv(overrides: {'AI_PROVIDER_ENABLED': 'false'}),
          ),
        ).validateActivation().reasonCode,
        'provider_disabled',
      );
      expect(
        AiProviderConfig.fromEnv(
          EnvConfig.fromMap(
            validEnabledEnv(overrides: {'AI_FREE_TIER_VERIFIED': 'false'}),
          ),
        ).validateActivation().reasonCode,
        'free_tier_unverified',
      );
      expect(
        AiProviderConfig.fromEnv(
          EnvConfig.fromMap(
            validEnabledEnv(
              overrides: {'AI_PRIVACY_AUDIENCE_VERIFIED': 'false'},
            ),
          ),
        ).validateActivation().reasonCode,
        'privacy_audience_unverified',
      );
      expect(
        AiProviderConfig.fromEnv(
          EnvConfig.fromMap(
            validEnabledEnv(overrides: {'GEMINI_API_KEY': ''}),
          ),
        ).validateActivation().reasonCode,
        'missing_api_key',
      );
      expect(
        AiProviderConfig.fromEnv(
          EnvConfig.fromMap(
            validEnabledEnv(overrides: {'AI_PROJECT_DAILY_TOKEN_CAP': '0'}),
          ),
        ).validateActivation().reasonCode,
        'project_cap_unverified',
      );
    });
  });
}
