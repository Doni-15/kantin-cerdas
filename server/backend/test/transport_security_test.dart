import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kantin_cerdas_backend/src/core/config/env_config.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_service.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/data/ai_http_transport.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/data/gemini_ai_provider.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_catalog_query.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider_config.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_store.dart';
import 'package:kantin_cerdas_backend/src/modules/notifications/data/google_oauth_jwt_signer.dart';
import 'package:kantin_cerdas_backend/src/modules/notifications/data/http_fcm_transport.dart';
import 'package:kantin_cerdas_backend/src/modules/notifications/domain/fcm_transport.dart';
import 'package:kantin_cerdas_backend/src/modules/notifications/domain/notification_models.dart';
import 'package:kantin_cerdas_backend/src/modules/notifications/domain/notifications_config.dart';
import 'package:test/test.dart';

const _redirectCodes = <int>[301, 302, 303, 307, 308];

void main() {
  group('Transport request properties & contract checks (MockClient)', () {
    test(
      'IoAiHttpTransport & GeminiAiProvider set followRedirects=false, preserve POST contract, handle redirects/errors without leaking key',
      () async {
        const syntheticApiKey = 'synthetic-gemini-api-key-never-leak-777';
        http.BaseRequest? captured;
        String? capturedBody;

        final mockClient = MockClient.streaming((request, bodyStream) async {
          captured = request;
          capturedBody = await bodyStream.bytesToString();
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'candidates': [
                    {
                      'content': {
                        'parts': [
                          {
                            'text': jsonEncode({
                              'summary_text': 'Coba Nasi Goreng Kampus.',
                              'recommended_menu_ids': const <String>[],
                              'is_general_culinary': false,
                              'has_uncertainty_notice': false,
                            }),
                          },
                        ],
                      },
                    },
                  ],
                }),
              ),
            ),
            200,
          );
        });

        final logs = <String>[];
        final provider = GeminiAiProvider(
          config: const AiProviderConfig(
            enabled: true,
            apiKey: syntheticApiKey,
            baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
            model: 'gemini-3.5-flash-lite',
            freeTierVerified: true,
            audiencePrivacyVerified: true,
            projectDailyCap: 100,
            requestTimeout: Duration(seconds: 5),
          ),
          transport: IoAiHttpTransport(client: mockClient),
          logger: logs.add,
        );

        final reply = await provider.generateReply(
          const AiProviderRequest(
            sanitizedPrompt: 'Rekomendasi makan siang',
            maxBudget: 20000,
            isGeneralCulinaryQuery: false,
            hasAllergenOrNutritionQuery: false,
            includeUnavailable: false,
            catalogCandidates: [],
          ),
        );

        expect(reply.replyText, 'Coba Nasi Goreng Kampus.');
        expect(captured, isA<http.Request>());
        expect(captured!.method, 'POST');
        expect(captured!.followRedirects, isFalse);
        expect(
          captured!.url.toString(),
          'https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent',
        );
        expect(captured!.headers['x-goog-api-key'], syntheticApiKey);
        expect(captured!.headers['content-type'], contains('application/json'));
        expect(jsonDecode(capturedBody!), isA<Map<String, dynamic>>());

        // Redirects (301..308) and upstream errors must fail cleanly without leaking key
        for (final code in [..._redirectCodes, 401, 429, 500]) {
          final errLogs = <String>[];
          final errClient = MockClient((req) async {
            expect(req.followRedirects, isFalse);
            return http.Response(
              'upstream-error-$code',
              code,
              headers: code >= 300 && code < 400
                  ? const {'location': 'https://evil.example.test/steal'}
                  : const {},
            );
          });
          final errProvider = GeminiAiProvider(
            config: const AiProviderConfig(
              enabled: true,
              apiKey: syntheticApiKey,
              baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
              model: 'gemini-3.5-flash-lite',
              freeTierVerified: true,
              audiencePrivacyVerified: true,
              projectDailyCap: 100,
            ),
            transport: IoAiHttpTransport(client: errClient),
            logger: errLogs.add,
          );

          await expectLater(
            () => errProvider.generateReply(
              const AiProviderRequest(
                sanitizedPrompt: 'Makan apa',
                isGeneralCulinaryQuery: false,
                hasAllergenOrNutritionQuery: false,
                includeUnavailable: false,
                catalogCandidates: [],
              ),
            ),
            throwsA(
              isA<AiProviderException>().having(
                (e) => e.message,
                'message',
                isNot(contains(syntheticApiKey)),
              ),
            ),
          );
          expect(errLogs.join('\n'), isNot(contains(syntheticApiKey)));
        }
      },
    );

    test(
      'AiService preserves catalog fallback when Gemini transport receives a redirect response',
      () async {
        var redirectCalls = 0;
        final store = _FallbackAiStore();
        final logs = <String>[];
        const syntheticKey = 'synthetic-key-fallback-test';
        final redirectClient = MockClient((req) async {
          redirectCalls++;
          expect(req.url.host, 'generativelanguage.googleapis.com');
          expect(req.followRedirects, isFalse);
          expect(req.method, 'POST');
          expect(req.headers['x-goog-api-key'], syntheticKey);
          expect(req.url.toString(), isNot(contains(syntheticKey)));
          final wire = jsonDecode(req.body) as Map<String, dynamic>;
          final contents = wire['contents'] as List;
          final parts = (contents.single as Map)['parts'] as List;
          final context =
              jsonDecode((parts.single as Map)['text'] as String) as Map;
          expect(context['max_budget_idr'], 19999);
          final candidates = context['catalog_candidates'] as List;
          expect(candidates, hasLength(1));
          expect((candidates.single as Map)['price_idr'], 15000);
          expect(jsonEncode(context), isNot(contains(syntheticKey)));
          return http.Response(
            '',
            303,
            headers: const {'location': 'https://evil.example.test/steal'},
          );
        });
        const aiConfig = AiProviderConfig(
          enabled: true,
          apiKey: syntheticKey,
          baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
          model: 'gemini-3.5-flash-lite',
          freeTierVerified: true,
          audiencePrivacyVerified: true,
          projectDailyCap: 50,
          circuitBreakerThreshold: 3,
        );
        final service = AiService(
          store: store,
          provider: GeminiAiProvider(
            config: aiConfig,
            transport: IoAiHttpTransport(client: redirectClient),
            logger: logs.add,
          ),
          config: aiConfig,
        );

        final result = await service.chat(
          '11111111-1111-1111-1111-111111111111',
          message:
              'Cari nasi goreng yang cocok untuk makan siang di bawah 20000',
        );

        expect(redirectCalls, 1);
        expect(result.status, AiResponseStatus.aiUnavailable);
        expect(result.fallbackUsed, isTrue);
        expect(result.fallbackReason, 'serverError');
        expect(result.recommendations, isNotEmpty);
        expect(
          result.recommendations.single.id,
          _LegacyFallbackAiStore._sampleItem.id,
        );
        expect(result.recommendations.single.price, 15000);
        expect(result.recommendations.single.isOrderable, isTrue);
        expect(result.appliedMaxBudget, 19999);
        expect(store.structuredQueries.first.category, 'makanan');
        expect(store.structuredQueries.first.keyword, 'nasi goreng');
        expect(
          store.structuredQueries.every((q) => q.maxPrice == 19999),
          isTrue,
        );
        expect(store.searchCalls, 0);
        expect(store.reserveCalls, 1);
        expect(store.verifiedIds.single, [
          _LegacyFallbackAiStore._sampleItem.id,
        ]);
        expect(store.finalizedStatuses, ['dispatched', 'provider_error']);
        expect(logs.join('\n'), isNot(contains(syntheticKey)));
        expect(jsonEncode(result.toJson()), isNot(contains(syntheticKey)));
      },
    );

    test(
      'AiService fails closed for legacy store with hybrid category constraint',
      () async {
        final store = _LegacyFallbackAiStore();
        var providerCalls = 0;
        final client = MockClient((_) async {
          providerCalls++;
          throw StateError(
            'Provider must not be called without structured capability',
          );
        });
        const config = AiProviderConfig(
          enabled: true,
          apiKey: 'synthetic-legacy-test',
          baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
          model: 'gemini-3.5-flash-lite',
          freeTierVerified: true,
          audiencePrivacyVerified: true,
          projectDailyCap: 50,
        );
        final service = AiService(
          store: store,
          config: config,
          provider: GeminiAiProvider(
            config: config,
            transport: IoAiHttpTransport(client: client),
            logger: (_) {},
          ),
        );
        final result = await service.chat(
          '11111111-1111-1111-1111-111111111111',
          message:
              'Cari nasi goreng yang cocok untuk makan siang di bawah 20000',
        );
        expect(result.status, AiResponseStatus.aiUnavailable);
        expect(result.fallbackReason, 'catalog_retrieval_unavailable');
        expect(result.recommendations, isEmpty);
        expect(result.quota.usedToday, 0);
        expect(store.searchCalls, 0);
        expect(store.reserveCalls, 0);
        expect(providerCalls, 0);
      },
    );

    test(
      'HttpFcmTransport sets followRedirects=false, preserves POST contract, handles 301..308 & retries without leaking bearer',
      () async {
        const syntheticBearer = 'synthetic-fcm-bearer-token-999';
        http.BaseRequest? captured;
        String? capturedBody;

        final okClient = MockClient.streaming((request, bodyStream) async {
          captured = request;
          capturedBody = await bodyStream.bytesToString();
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(jsonEncode({'name': 'projects/demo/messages/ok-1'})),
            ),
            200,
          );
        });

        final cfg = NotificationsConfig.fromEnv(
          EnvConfig.fromMap(const {
            'FCM_ENABLED': 'true',
            'FCM_PROJECT_ID': 'demo-proj',
            'FCM_CLIENT_EMAIL': 'svc@demo-proj.iam.gserviceaccount.com',
            'FCM_PRIVATE_KEY': 'synthetic-key',
          }),
        );
        final transport = HttpFcmTransport(
          config: cfg,
          httpClient: okClient,
          tokenProvider: _StubTokenProvider(syntheticBearer),
        );

        final res = await transport.send(_sampleFcmPayload());
        expect(res.outcome, FcmDeliveryOutcome.sent);
        expect(captured, isA<http.Request>());
        expect(captured!.method, 'POST');
        expect(captured!.followRedirects, isFalse);
        expect(
          captured!.url.toString(),
          'https://fcm.googleapis.com/v1/projects/demo-proj/messages:send',
        );
        expect(captured!.headers['authorization'], 'Bearer $syntheticBearer');
        expect(captured!.headers['content-type'], contains('application/json'));
        expect(jsonDecode(capturedBody!), contains('message'));

        // All redirect codes must fail permanently without leaking bearer token
        for (final code in _redirectCodes) {
          final redirClient = MockClient((req) async {
            expect(req.followRedirects, isFalse);
            return http.Response(
              '',
              code,
              headers: const {'location': 'https://evil.example.test/steal'},
            );
          });
          final redirTransport = HttpFcmTransport(
            config: cfg,
            httpClient: redirClient,
            tokenProvider: _StubTokenProvider(syntheticBearer),
          );
          final out = await redirTransport.send(_sampleFcmPayload());
          expect(out.outcome, FcmDeliveryOutcome.failedPermanent);
          expect(out.errorCode, 'FCM_HTTP_$code');
          expect(out.errorCode, isNot(contains(syntheticBearer)));
        }
      },
    );

    test(
      'GoogleOAuth2TokenProvider sets followRedirects=false, preserves form POST contract, and rejects 301..308 without leaking assertion',
      () async {
        final syntheticDerBase64 = _buildSyntheticPkcs1Base64();
        http.BaseRequest? captured;
        String? capturedBody;

        final okClient = MockClient.streaming((request, bodyStream) async {
          captured = request;
          capturedBody = await bodyStream.bytesToString();
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'access_token': 'synthetic-oauth-access-token',
                  'expires_in': 3600,
                }),
              ),
            ),
            200,
          );
        });

        final provider = GoogleOAuth2TokenProvider(
          clientEmail: 'svc@demo-proj.iam.gserviceaccount.com',
          privateKeyPem: syntheticDerBase64,
          tokenUri: 'https://oauth2.googleapis.com/token',
          httpClient: okClient,
        );

        final token = await provider.getAccessToken();
        expect(token, 'synthetic-oauth-access-token');
        expect(captured, isA<http.Request>());
        expect(captured!.method, 'POST');
        expect(captured!.followRedirects, isFalse);
        expect(captured!.url.toString(), 'https://oauth2.googleapis.com/token');
        expect(
          captured!.headers['content-type'],
          contains('application/x-www-form-urlencoded'),
        );
        final parsedFields = Uri.splitQueryString(capturedBody!);
        expect(
          parsedFields['grant_type'],
          'urn:ietf:params:oauth:grant-type:jwt-bearer',
        );
        expect(parsedFields['assertion']?.split('.').length, 3);

        for (final code in _redirectCodes) {
          final redirClient = MockClient((req) async {
            expect(req.followRedirects, isFalse);
            return http.Response(
              '',
              code,
              headers: const {'location': 'https://evil.example.test/steal'},
            );
          });
          final redirProvider = GoogleOAuth2TokenProvider(
            clientEmail: 'svc@demo-proj.iam.gserviceaccount.com',
            privateKeyPem: syntheticDerBase64,
            tokenUri: 'https://oauth2.googleapis.com/token',
            httpClient: redirClient,
          );
          await expectLater(
            redirProvider.getAccessToken,
            throwsA(
              isA<StateError>().having(
                (e) => e.message,
                'message',
                allOf(
                  equals('OAUTH_TOKEN_HTTP_$code'),
                  isNot(contains(syntheticDerBase64)),
                ),
              ),
            ),
          );
        }
      },
    );
  });

  group('Real dart:io HttpServer loopback proofs (redirects never followed)', () {
    Future<void> verifyNoRedirectOnLoopback({
      required String label,
      required Future<int> Function(Uri startUri, http.Client client) invoke,
    }) async {
      for (final code in _redirectCodes) {
        final targetSrv = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        var targetHits = 0;
        targetSrv.listen((req) async {
          targetHits++;
          req.response.statusCode = 200;
          await req.response.close();
        });

        final primarySrv = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        var primaryHits = 0;
        var sameHostTargetHits = 0;
        late String currentLocation;
        primarySrv.listen((req) async {
          if (req.uri.path == '/same-host-target') {
            sameHostTargetHits++;
            req.response.statusCode = 200;
            await req.response.close();
            return;
          }
          primaryHits++;
          req.response.statusCode = code;
          req.response.headers.set('location', currentLocation);
          await req.response.close();
        });

        try {
          final targets = <({String kind, String url})>[
            (
              kind: 'same-host',
              url: 'http://127.0.0.1:${primarySrv.port}/same-host-target',
            ),
            (
              kind: 'cross-host',
              url: 'http://localhost:${targetSrv.port}/cross-host-steal',
            ),
            (
              kind: 'non-https-http',
              url: 'http://127.0.0.1:${targetSrv.port}/insecure-http',
            ),
          ];

          for (final target in targets) {
            primaryHits = 0;
            sameHostTargetHits = 0;
            targetHits = 0;
            currentLocation = target.url;

            final ioClient = http.Client();
            try {
              final status = await invoke(
                Uri.parse('http://127.0.0.1:${primarySrv.port}'),
                ioClient,
              );
              expect(
                status,
                code,
                reason: '$label HTTP $code (${target.kind})',
              );
              expect(
                primaryHits,
                1,
                reason:
                    '$label must issue exactly 1 request ($code ${target.kind})',
              );
              expect(
                sameHostTargetHits,
                0,
                reason: '$label must never follow same-host redirect ($code)',
              );
              expect(
                targetHits,
                0,
                reason:
                    '$label must never follow ${target.kind} redirect ($code)',
              );
            } finally {
              ioClient.close();
            }
          }
        } finally {
          await primarySrv.close(force: true);
          await targetSrv.close(force: true);
        }
      }
    }

    test(
      'IoAiHttpTransport never follows 301/302/303/307/308 (same-host, cross-host, HTTP) and enforces body stream timeout',
      () async {
        await verifyNoRedirectOnLoopback(
          label: 'IoAiHttpTransport',
          invoke: (baseUri, client) async {
            final transport = IoAiHttpTransport(client: client);
            final resp = await transport.postJson(
              baseUri.resolve(
                '/v1beta/models/gemini-3.5-flash-lite:generateContent',
              ),
              headers: const {
                'content-type': 'application/json',
                'x-goog-api-key': 'synthetic-loopback-gemini-key',
              },
              body: const {'ping': true},
              timeout: const Duration(seconds: 3),
            );
            return resp.statusCode;
          },
        );

        final stallSrv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        stallSrv.listen((req) async {
          req.response.statusCode = 200;
          req.response.write('partial-chunk');
          await req.response.flush();
        });
        final ioClient = http.Client();
        try {
          final transport = IoAiHttpTransport(client: ioClient);
          await expectLater(
            () => transport.postJson(
              Uri.parse('http://127.0.0.1:${stallSrv.port}/stall'),
              headers: const {'content-type': 'application/json'},
              body: const {'ping': true},
              timeout: const Duration(milliseconds: 120),
            ),
            throwsA(isA<TimeoutException>()),
          );
        } finally {
          ioClient.close();
          await stallSrv.close(force: true);
        }
      },
    );

    test(
      'HttpFcmTransport never follows 301/302/303/307/308 (same-host, cross-host, HTTP) and enforces body stream timeout',
      () async {
        await verifyNoRedirectOnLoopback(
          label: 'HttpFcmTransport',
          invoke: (baseUri, client) async {
            final cfg = NotificationsConfig(
              fcmEnabled: true,
              fcmProjectId: 'demo-proj',
              fcmClientEmail: 'svc@demo-proj.iam.gserviceaccount.com',
              fcmPrivateKey: 'synthetic-key',
              fcmTokenUri: 'https://oauth2.googleapis.com/token',
              fcmApiBaseUrl: baseUri.toString(),
              fcmRequestTimeout: const Duration(seconds: 3),
              fcmMaxRetryAttempts: 5,
              fcmWorkerEnabled: false,
              fcmWorkerPollInterval: const Duration(seconds: 3),
              supabaseBroadcastEnabled: false,
              realtimeSignalPollInterval: const Duration(milliseconds: 500),
              realtimeStreamHeartbeat: const Duration(seconds: 15),
              realtimeSessionRecheck: const Duration(seconds: 5),
            );
            final transport = HttpFcmTransport(
              config: cfg,
              httpClient: client,
              tokenProvider: _StubTokenProvider('synthetic-loopback-bearer'),
            );
            final res = await transport.send(_sampleFcmPayload());
            expect(res.outcome, FcmDeliveryOutcome.failedPermanent);
            return int.parse(res.errorCode!.replaceFirst('FCM_HTTP_', ''));
          },
        );

        final stallSrv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        stallSrv.listen((req) async {
          req.response.statusCode = 200;
          req.response.write('{"name":"stalling');
          await req.response.flush();
        });
        final ioClient = http.Client();
        try {
          final cfg = NotificationsConfig(
            fcmEnabled: true,
            fcmProjectId: 'demo-proj',
            fcmClientEmail: 'svc@demo-proj.iam.gserviceaccount.com',
            fcmPrivateKey: 'synthetic-key',
            fcmTokenUri: 'https://oauth2.googleapis.com/token',
            fcmApiBaseUrl: 'http://127.0.0.1:${stallSrv.port}',
            fcmRequestTimeout: const Duration(milliseconds: 120),
            fcmMaxRetryAttempts: 5,
            fcmWorkerEnabled: false,
            fcmWorkerPollInterval: const Duration(seconds: 3),
            supabaseBroadcastEnabled: false,
            realtimeSignalPollInterval: const Duration(milliseconds: 500),
            realtimeStreamHeartbeat: const Duration(seconds: 15),
            realtimeSessionRecheck: const Duration(seconds: 5),
          );
          final transport = HttpFcmTransport(
            config: cfg,
            httpClient: ioClient,
            tokenProvider: _StubTokenProvider('synthetic-loopback-bearer'),
          );
          final out = await transport.send(_sampleFcmPayload());
          expect(out.outcome, FcmDeliveryOutcome.retryable);
          expect(out.errorCode, 'FCM_TIMEOUT');
        } finally {
          ioClient.close();
          await stallSrv.close(force: true);
        }
      },
    );

    test(
      'GoogleOAuth2TokenProvider never follows 301/302/303/307/308 (same-host, cross-host, HTTP) and enforces body stream timeout',
      () async {
        final syntheticKey = _buildSyntheticPkcs1Base64();

        await verifyNoRedirectOnLoopback(
          label: 'GoogleOAuth2TokenProvider',
          invoke: (baseUri, client) async {
            final provider = GoogleOAuth2TokenProvider(
              clientEmail: 'svc@demo-proj.iam.gserviceaccount.com',
              privateKeyPem: syntheticKey,
              tokenUri: baseUri.resolve('/token').toString(),
              httpClient: client,
              timeout: const Duration(seconds: 3),
            );
            try {
              await provider.getAccessToken();
              fail('Expected StateError on redirect');
            } on StateError catch (err) {
              expect(err.message, startsWith('OAUTH_TOKEN_HTTP_'));
              return int.parse(
                err.message.replaceFirst('OAUTH_TOKEN_HTTP_', ''),
              );
            }
          },
        );

        final stallSrv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        stallSrv.listen((req) async {
          req.response.statusCode = 200;
          req.response.write('{"access_token":"partial');
          await req.response.flush();
        });
        final ioClient = http.Client();
        try {
          final provider = GoogleOAuth2TokenProvider(
            clientEmail: 'svc@demo-proj.iam.gserviceaccount.com',
            privateKeyPem: syntheticKey,
            tokenUri: 'http://127.0.0.1:${stallSrv.port}/token',
            httpClient: ioClient,
            timeout: const Duration(milliseconds: 120),
          );
          await expectLater(
            provider.getAccessToken,
            throwsA(isA<TimeoutException>()),
          );
        } finally {
          ioClient.close();
          await stallSrv.close(force: true);
        }
      },
    );
  });
}

FcmMessagePayload _sampleFcmPayload() {
  return FcmMessagePayload.tryBuild(
    const PendingPushDelivery(
      deliveryId: 'del-sec-1',
      notificationEventId: 'evt-sec-1',
      orderId: '55555555-5555-5555-5555-555555555551',
      orderNumber: '00042',
      stallName: 'Kantin Uji',
      recipientId: '11111111-1111-1111-1111-111111111111',
      recipientRole: 'customer',
      eventType: 'order_ready',
      deviceId: 'dev-sec-1',
      bindingId: 'aaaaaaaa-ffff-4000-8000-000000000925',
      fcmToken: 'fcm_token_synthetic_1234567890',
      attemptCount: 1,
      maxAttempts: 5,
    ),
  )!;
}

/// Builds a synthetic 512-bit ASN.1 DER PKCS#1 RSA key encoded as plain base64
/// (without PEM headers) solely for exercising RS256 signing in unit tests.
String _buildSyntheticPkcs1Base64() {
  List<int> derLength(int len) {
    if (len < 0x80) return [len];
    final bytes = <int>[];
    var v = len;
    while (v > 0) {
      bytes.insert(0, v & 0xff);
      v >>= 8;
    }
    return [0x80 | bytes.length, ...bytes];
  }

  List<int> derInt(BigInt value) {
    final hex = value.toRadixString(16);
    final padded = hex.length.isOdd ? '0$hex' : hex;
    final bytes = <int>[
      for (var i = 0; i < padded.length; i += 2)
        int.parse(padded.substring(i, i + 2), radix: 16),
    ];
    if (bytes.first >= 0x80) {
      bytes.insert(0, 0x00);
    }
    return [0x02, ...derLength(bytes.length), ...bytes];
  }

  final n = (BigInt.one << 511) + BigInt.from(15);
  final e = BigInt.from(65537);
  final d = BigInt.from(17);
  final body = <int>[
    ...derInt(BigInt.zero),
    ...derInt(n),
    ...derInt(e),
    ...derInt(d),
  ];
  final seq = Uint8List.fromList([0x30, ...derLength(body.length), ...body]);
  return base64Encode(seq);
}

class _StubTokenProvider extends GoogleOAuth2TokenProvider {
  _StubTokenProvider(this._token)
    : super(
        clientEmail: 'stub@example.invalid',
        privateKeyPem: '',
        tokenUri: 'https://oauth2.googleapis.com/token',
        httpClient: MockClient((_) async => http.Response('', 500)),
      );

  final String _token;

  @override
  Future<String> getAccessToken() async => _token;
}

class _LegacyFallbackAiStore implements AiStore {
  int searchCalls = 0;
  int reserveCalls = 0;
  final verifiedIds = <List<String>>[];
  final finalizedStatuses = <String>[];

  static const _quota = AiQuotaSnapshot(
    jakartaDate: '2026-11-27',
    dailyLimit: 10,
    usedToday: 0,
    remainingToday: 10,
    projectCapConfigured: true,
    projectQuotaKnown: true,
    projectDailyCap: 50,
    projectRemainingToday: 50,
  );

  static const _sampleItem = AiMenuRecommendation(
    id: '77777777-7777-7777-7777-777777777771',
    name: 'Nasi Goreng Kampus',
    description: 'Nasi goreng hangat',
    category: 'Makanan Berat',
    price: 15000,
    hasPhoto: false,
    isAvailable: true,
    isOrderable: true,
    stall: AiStallSummary(
      id: '44444444-4444-4444-4444-444444444444',
      name: 'Kantin Uji',
      block: 'Blok A',
      waitMinutes: 10,
      isOpen: true,
      ownerIsActive: true,
    ),
  );

  @override
  Future<AiQuotaSnapshot> getQuotaStatus(
    String customerId, {
    required int dailyLimit,
    required int projectDailyCap,
    DateTime? now,
  }) async => _quota;

  @override
  Future<AiQuotaReservation> reserveCall(
    String customerId, {
    required String requestKind,
    required String providerModel,
    required int dailyLimit,
    required int projectDailyCap,
    DateTime? now,
  }) async {
    reserveCalls++;
    return const AiQuotaReservation(
      reserved: true,
      reason: 'ok',
      attemptId: 'att-sec-1',
      quota: _quota,
    );
  }

  @override
  Future<void> finalizeAttempt(
    String customerId, {
    required String attemptId,
    required String status,
  }) async {
    finalizedStatuses.add(status);
  }

  @override
  Future<List<AiMenuRecommendation>> searchCatalog({
    required String query,
    int? maxPrice,
    bool includeUnavailable = false,
    int limit = 24,
  }) async {
    searchCalls++;
    return maxPrice == null || _sampleItem.price <= maxPrice
        ? const [_sampleItem]
        : const [];
  }

  @override
  Future<List<AiMenuRecommendation>> verifyMenuCandidates(
    List<String> menuIds, {
    int? maxPrice,
    bool includeUnavailable = false,
  }) async {
    verifiedIds.add(List.of(menuIds));
    return menuIds.contains(_sampleItem.id) &&
            (maxPrice == null || _sampleItem.price <= maxPrice) &&
            (includeUnavailable || _sampleItem.isOrderable)
        ? const [_sampleItem]
        : const [];
  }
}

/// Single synthetic row models the structured RPC capability needed by this
/// transport-specific test. It never delegates to the production predicate.
class _FallbackAiStore extends _LegacyFallbackAiStore
    implements AiStructuredCatalogStore {
  final structuredQueries = <AiCatalogQuery>[];

  @override
  Future<AiCatalogSelection> selectCatalog(AiCatalogQuery query) async {
    structuredQueries.add(query);
    const item = _LegacyFallbackAiStore._sampleItem;
    final category = item.category.toLowerCase();
    final categoryMatches =
        query.category == null ||
        query.category == category ||
        query.category == 'makanan';
    final keywordMatches = query.keyword
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((token) => token.length >= 2)
        .every(
          '${item.name} ${item.description} ${item.category} ${item.stall.name}'
              .toLowerCase()
              .contains,
        );
    final matches =
        categoryMatches &&
        keywordMatches &&
        (query.maxPrice == null || item.price <= query.maxPrice!) &&
        (query.includeUnavailable ||
            (item.isOrderable &&
                item.isAvailable &&
                item.stall.isOpen &&
                item.stall.ownerIsActive)) &&
        (query.stallName == null ||
            item.stall.name.toLowerCase() == query.stallName) &&
        (query.exactName == null || item.name.toLowerCase() == query.exactName);
    return AiCatalogSelection(
      items: matches && query.limit > 0 ? const [item] : const [],
      matchingCount: matches ? 1 : 0,
      tieCount: matches ? 1 : 0,
    );
  }
}
