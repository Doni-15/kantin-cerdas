import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:kantin_cerdas/app/kantin_cerdas_app.dart';
import 'package:kantin_cerdas/core/network/kc_http_client.dart';
import 'package:kantin_cerdas/core/router/kc_theme_controller.dart';
import 'package:kantin_cerdas/core/storage/kc_session_storage.dart';
import 'package:kantin_cerdas/features/ai/application/ai_controller.dart';
import 'package:kantin_cerdas/features/ai/data/storage/kc_ai_chat_storage.dart';
import 'package:kantin_cerdas/features/ai/presentation/pages/food_assistant_page.dart';
import 'package:kantin_cerdas/features/ai/presentation/widgets/conversation_history_panel.dart';
import 'package:kantin_cerdas/features/auth/application/auth_controller.dart';
import 'package:kantin_cerdas/features/customer/presentation/pages/customer_shell_page.dart';
import 'package:kantin_cerdas/features/notifications/data/clients/push_messaging_client.dart';
import 'package:kantin_cerdas/features/notifications/data/clients/realtime_sse_client.dart';
import 'package:kantin_cerdas/features/notifications/data/models/notification_models.dart';
import 'package:kantin_cerdas/features/notifications/data/repositories/notifications_repository.dart';

class _ShellNavTransport implements KcHttpTransport {
  @override
  Future<KcHttpResponse> send({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    Uint8List? body,
    required Duration timeout,
  }) async {
    KcHttpResponse ok(Object? data) => KcHttpResponse(
      statusCode: 200,
      headers: const {'content-type': 'application/json'},
      bodyBytes: Uint8List.fromList(
        utf8.encode(jsonEncode({'success': true, 'data': data})),
      ),
    );

    if (uri.path == '/v1/auth/login') {
      return ok({
        'access_token': 'tok-cust-shell',
        'refresh_token': 'ref-cust-shell',
        'expires_at': DateTime.now()
            .toUtc()
            .add(const Duration(hours: 1))
            .toIso8601String(),
        'account': {
          'id': 'cust-shell-1',
          'email': 'cust@kampus.ac.id',
          'display_name': 'Mahasiswa Uji',
          'role': 'customer',
          'has_photo': false,
          'can_manage_credentials': true,
          'profile_complete': true,
        },
      });
    }
    if (uri.path == '/v1/catalog/stalls') {
      return ok({'items': <Object?>[], 'total': 0});
    }
    if (uri.path == '/v1/customer/cart') {
      return ok({
        'draft_version': 1,
        'items': <Object?>[],
        'subtotal': 0,
        'item_count': 0,
        'can_checkout': false,
        'has_price_changes': false,
      });
    }
    if (uri.path == '/v1/customer/owner-application') {
      return ok({
        'active_order_indicator': {'has_active_orders': false},
        'latest_application': null,
      });
    }
    if (uri.path == '/v1/ai/status') {
      return ok({
        'api_contract_version': 2,
        'assistant_name': 'Bow Wow',
        'provider_enabled': true,
        'provider_ready': true,
        'reason_code': 'ready',
        'reason_message': 'Bow Wow siap digunakan.',
        'quota': {
          'jakarta_date': '2026-12-07',
          'unit': 'tokens',
          'daily_token_limit': 4000,
          'used_tokens': 400,
          'reserved_tokens': 0,
          'remaining_tokens': 3600,
          'reset_schedule': '00:00 WIB (Asia/Jakarta)',
          'project_cap_configured': true,
          'project_quota_known': true,
        },
      });
    }
    if (uri.path == '/v1/ai/conversations') {
      return ok({
        'conversations': [
          {
            'id': '88888888-8888-4888-8888-000000000001',
            'title': 'Makan siang di bawah Rp15.000',
            'turn_count': 1,
            'created_at': '2026-12-07T04:00:00Z',
            'updated_at': '2026-12-07T04:00:00Z',
          },
        ],
        'has_more': false,
        'total_count': 1,
        'next_cursor': null,
      });
    }
    return ok(<String, Object?>{});
  }

  @override
  void close() {}
}

class _IdleSse implements KcSseClient {
  final List<StreamController<RealtimeSseEvent>> _controllers = [];

  @override
  Stream<RealtimeSseEvent> connect({
    required String bearerToken,
    int afterSeq = 0,
  }) {
    final c = StreamController<RealtimeSseEvent>();
    _controllers.add(c);
    return c.stream;
  }

  @override
  void close() {
    for (final c in _controllers) {
      if (!c.isClosed) c.close();
    }
  }
}

class _NoopNotifRepo implements NotificationsRepository {
  @override
  Future<RealtimeChannelGrantDto> getChannelGrant({
    required String bearerToken,
  }) => throw UnimplementedError();

  @override
  Future<NotificationsStatusDto> getStatus({required String bearerToken}) =>
      throw UnimplementedError();

  @override
  Future<RealtimeSignalsPageDto> pollSignals({
    required String bearerToken,
    int afterSeq = 0,
    int limit = 50,
  }) => throw UnimplementedError();

  @override
  Future<PushDeviceRegistrationDto> registerDevice({
    required String bearerToken,
    required String deviceId,
    required String fcmToken,
    String platform = 'android',
  }) async => PushDeviceRegistrationDto(
    id: 'reg-1',
    deviceId: deviceId,
    platform: platform,
    isActive: true,
    updatedAt: DateTime.utc(2026, 12, 7),
  );

  @override
  Future<PushDeviceRevocationDto> revokeDevice({
    required String bearerToken,
    required String deviceId,
    String? bindingId,
  }) async => PushDeviceRevocationDto(
    deviceId: deviceId,
    revoked: true,
    topicsRotated: true,
  );
}

void main() {
  testWidgets(
    'CustomerShellPage -> Bow Wow Back navigation works across Light, Dark, mobile (< 840dp), and adaptive wide (>= 840dp) layouts',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final scenarios = [
        (label: 'Mobile Light', size: const Size(390, 844), mode: ThemeMode.light, isWide: false),
        (label: 'Mobile Dark', size: const Size(390, 844), mode: ThemeMode.dark, isWide: false),
        (label: 'Wide Light', size: const Size(1024, 720), mode: ThemeMode.light, isWide: true),
        (label: 'Wide Dark', size: const Size(1024, 720), mode: ThemeMode.dark, isWide: true),
      ];

      for (final sc in scenarios) {
        tester.view.physicalSize = sc.size;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kcHttpTransportProvider.overrideWithValue(_ShellNavTransport()),
              kcSessionStorageProvider.overrideWithValue(
                InMemoryKcSessionStorage(),
              ),
              kcAiChatStorageProvider.overrideWithValue(
                InMemoryKcAiChatStorage(),
              ),
              aiStatusClockProvider.overrideWithValue(
                () => DateTime.utc(2026, 12, 7, 5),
              ),
              kcSseClientProvider.overrideWithValue(_IdleSse()),
              notificationsRepositoryProvider.overrideWithValue(
                _NoopNotifRepo(),
              ),
              pushMessagingClientProvider.overrideWithValue(
                const SafeFallbackPushMessagingClient(),
              ),
            ],
            child: const KantinCerdasApp(autoRestoreSession: false),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(KantinCerdasApp)),
        );
        container.read(kcThemeModeProvider.notifier).setThemeMode(sc.mode);
        await container
            .read(authControllerProvider.notifier)
            .login(email: 'cust@kampus.ac.id', password: 'Password123!');
        await tester.pumpAndSettle();

        expect(find.byType(CustomerShellPage), findsOneWidget, reason: sc.label);

        // Buka Bow Wow langsung dari CustomerShellPage nyata.
        await tester.tap(find.byIcon(Icons.smart_toy_rounded));
        await tester.pumpAndSettle();

        expect(find.byType(FoodAssistantPage), findsOneWidget, reason: sc.label);

        // Pastikan brightness tema Material cocok dengan mode Light/Dark yang diharapkan.
        final brightness = Theme.of(
          tester.element(find.byType(FoodAssistantPage)),
        ).brightness;
        expect(
          brightness,
          sc.mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
          reason: sc.label,
        );

        // Pastikan sidebar adaptif atau tombol drawer riwayat mobile tampil sesuai lebar layar.
        if (sc.isWide) {
          expect(find.byType(ConversationHistoryPanel), findsOneWidget, reason: sc.label);
          expect(find.byTooltip('Riwayat percakapan'), findsNothing, reason: sc.label);
        } else {
          expect(find.byTooltip('Riwayat percakapan'), findsOneWidget, reason: sc.label);
        }

        // Pastikan tombol Back tersedia dan kembali dengan bersih ke CustomerShellPage.
        final backBtn = find.descendant(
          of: find.byType(FoodAssistantPage),
          matching: find.byType(BackButton),
        );
        expect(backBtn, findsOneWidget, reason: sc.label);
        await tester.tap(backBtn);
        await tester.pumpAndSettle();

        expect(find.byType(FoodAssistantPage), findsNothing, reason: sc.label);
        expect(find.byType(CustomerShellPage), findsOneWidget, reason: sc.label);
        expect(tester.takeException(), isNull, reason: sc.label);
      }
    },
  );
}
