import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kantin_cerdas/core/network/kc_api_exception.dart';
import 'package:kantin_cerdas/core/session/kc_session_epoch.dart';
import 'package:kantin_cerdas/features/ai/application/ai_controller.dart';
import 'package:kantin_cerdas/features/ai/application/ai_state.dart';
import 'package:kantin_cerdas/features/ai/data/repositories/ai_repository.dart';

AiQuotaSnapshotDto quota(String day, int used) => AiQuotaSnapshotDto(
  jakartaDate: day, dailyLimit: 10, usedToday: used, remainingToday: 10 - used,
  resetSchedule: '00:00 WIB (Asia/Jakarta)', projectCapConfigured: false,
  projectQuotaKnown: false,
);

AiStatusSnapshotDto status(String day, int used) => AiStatusSnapshotDto(
  providerEnabled: true, providerReady: true, model: 'fixture',
  fallbackActive: false, reasonCode: 'ready', reasonMessage: 'Ready',
  quota: quota(day, used),
);

class _StatusRepo implements AiRepository {
  late Future<AiStatusSnapshotDto> Function() respondStatus;
  late Future<AiChatResultDto> Function() respondChat;
  final statusTokens = <String>[];
  int chatCalls = 0;

  @override
  Future<AiStatusSnapshotDto> getStatus({required String bearerToken}) {
    statusTokens.add(bearerToken);
    return respondStatus();
  }

  @override
  Future<AiChatResultDto> chat({required String bearerToken, required String message,
    int? maxBudget, bool? includeUnavailable}) {
    chatCalls++;
    return respondChat();
  }

  @override
  Future<AiCatalogRecommendationsDto> recommendCatalog({required String bearerToken,
    String query = '', int? maxBudget, bool includeUnavailable = false}) async =>
      const AiCatalogRecommendationsDto(items: []);
}

AiChatResultDto reply(String day, int used) => AiChatResultDto(
  status: AiResponseStatus.aiResponse, reply: 'Verified result',
  recommendations: const [], isGeneralCulinary: true, isVerifiedCatalogData: false,
  hasUncertaintyNotice: false, fallbackUsed: false, quota: quota(day, used),
  providerEnabled: true, providerModel: 'fixture',
);

void main() {
  late DateTime now;
  late _StatusRepo repo;
  late KcSessionEpoch epoch;
  late ProviderContainer container;
  const day = '2026-11-28';
  const nextDay = '2026-11-29';
  setUp(() {
    now = DateTime.utc(2026, 11, 28, 16, 59, 50); // 23:59:50 WIB
    repo = _StatusRepo();
    epoch = KcSessionEpoch()..beginSession('fixture-a');
    container = ProviderContainer(overrides: [
      aiRepositoryProvider.overrideWithValue(repo),
      kcSessionEpochProvider.overrideWithValue(epoch),
      aiStatusClockProvider.overrideWithValue(() => now),
    ]);
    addTearDown(container.dispose);
  });

  test('FIX-005 same day fresh, WIB midnight and TTL expiry exact request counts', () async {
    repo.respondStatus = () async => status(day, 2);
    final controller = container.read(aiAssistantControllerProvider.notifier);
    await controller.ensureStatusLoaded(bearerToken: 'fixture-a');
    now = now.add(const Duration(seconds: 5));
    await controller.ensureStatusLoaded(bearerToken: 'fixture-a');
    expect(repo.statusTokens, ['fixture-a']);
    now = now.add(const Duration(seconds: 5)); // midnight, TTL still fresh
    repo.respondStatus = () async => status(nextDay, 0);
    await controller.ensureStatusLoaded(bearerToken: 'fixture-a');
    expect(repo.statusTokens, ['fixture-a', 'fixture-a']);
    expect(container.read(aiAssistantControllerProvider).verifiedQuota?.jakartaDate, nextDay);
    now = now.add(const Duration(seconds: 60));
    await controller.ensureStatusLoaded(bearerToken: 'fixture-a');
    expect(repo.statusTokens, ['fixture-a', 'fixture-a', 'fixture-a']);
  });

  test('FIX-005 coalesces status and protects chat quota from late status response', () async {
    final pending = Completer<AiStatusSnapshotDto>();
    repo.respondStatus = () => pending.future;
    repo.respondChat = () async => reply(day, 4);
    final controller = container.read(aiAssistantControllerProvider.notifier);
    final load = controller.loadStatus(bearerToken: 'fixture-a');
    final duplicate = controller.ensureStatusLoaded(bearerToken: 'fixture-a');
    expect(repo.statusTokens, ['fixture-a']);
    expect(await controller.sendMessage('query', bearerToken: 'fixture-a'), isTrue);
    pending.complete(status(day, 3));
    await Future.wait([load, duplicate]);
    expect(container.read(aiAssistantControllerProvider).verifiedQuota?.usedToday, 4);
    repo.respondStatus = () async => status('2026-11-27', 9);
    await controller.loadStatus(bearerToken: 'fixture-a');
    expect(container.read(aiAssistantControllerProvider).verifiedQuota?.jakartaDate, day);
    expect(container.read(aiAssistantControllerProvider).verifiedQuota?.usedToday, 4);
  });

  test('FIX-005 uncertain delivery verifies status using original session token without replay', () async {
    final pending = Completer<AiStatusSnapshotDto>();
    final verified = Completer<AiStatusSnapshotDto>();
    repo.respondStatus = () => repo.statusTokens.length == 1 ? pending.future : verified.future;
    repo.respondChat = () async => throw KcApiException.timeout();
    final controller = container.read(aiAssistantControllerProvider.notifier);
    final initial = controller.loadStatus(bearerToken: 'fixture-a');
    expect(await controller.sendMessage('query', bearerToken: 'fixture-a'), isFalse);
    expect(repo.chatCalls, 1);
    expect(repo.statusTokens, ['fixture-a']);
    pending.complete(status(day, 1));
    await initial;
    await Future<void>.delayed(Duration.zero);
    expect(repo.statusTokens, ['fixture-a', 'fixture-a']);
    verified.complete(status(day, 2));
    await Future<void>.delayed(Duration.zero);
    expect(repo.chatCalls, 1);
    expect(container.read(aiAssistantControllerProvider).verifiedQuota?.usedToday, 2);
    expect(container.read(aiAssistantControllerProvider).errorMessage, isNotNull);
  });

  test('FIX-005 late prior-session status cannot overwrite account B', () async {
    final pending = Completer<AiStatusSnapshotDto>();
    repo.respondStatus = () => pending.future;
    final first = container.read(aiAssistantControllerProvider.notifier);
    final old = first.loadStatus(bearerToken: 'fixture-a');
    epoch.beginTermination();
    container.invalidate(aiAssistantControllerProvider);
    epoch.beginSession('fixture-b');
    repo.respondStatus = () async => status(nextDay, 0);
    final second = container.read(aiAssistantControllerProvider.notifier);
    await second.loadStatus(bearerToken: 'fixture-b');
    pending.complete(status(day, 9));
    await old;
    expect(repo.statusTokens, ['fixture-a', 'fixture-b']);
    expect(container.read(aiAssistantControllerProvider).verifiedQuota?.jakartaDate, nextDay);
    expect(container.read(aiAssistantControllerProvider).verifiedQuota?.usedToday, 0);
  });
}
