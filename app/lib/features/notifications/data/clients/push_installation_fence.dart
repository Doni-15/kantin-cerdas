import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kantin_cerdas/features/notifications/data/models/notification_models.dart';

/// Mengoordinasikan binding terautentikasi saat ini dengan receiver Android.
/// Hanya metadata binding dan role yang bersifat opak yang melewati channel ini.
abstract interface class PushInstallationFence {
  Future<bool> bind({required String bindingId, required String role});
  Future<bool> clear([String? expectedBindingId]);
  Future<bool> claimForeground(IncomingPushMessage message);
}

class AndroidPushInstallationFence implements PushInstallationFence {
  const AndroidPushInstallationFence();

  static const _channel = MethodChannel(
    'id.kantincerdas.app/order_notifications',
  );

  @override
  Future<bool> bind({required String bindingId, required String role}) =>
      _invoke('bind', {'binding_id': bindingId, 'role': role});

  @override
  Future<bool> clear([String? expectedBindingId]) =>
      _invoke('clear', expectedBindingId);

  @override
  Future<bool> claimForeground(IncomingPushMessage message) {
    final bindingId = message.bindingId;
    final expiresAt = message.expiresAt;
    if (bindingId == null || expiresAt == null) return Future.value(false);
    return _invoke('claimForeground', {
      'binding_id': bindingId,
      'event_id': message.eventId,
      'event_type': message.eventTypeRaw,
      'order_id': message.orderId,
      'recipient_role': message.recipientRoleRaw,
      'expires_at': expiresAt.toUtc().toIso8601String(),
    });
  }

  Future<bool> _invoke(String method, Object? arguments) async {
    try {
      return await _channel.invokeMethod<bool>(method, arguments) == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}

final pushInstallationFenceProvider = Provider<PushInstallationFence?>(
  (ref) => const bool.fromEnvironment('KC_FCM_ENABLED')
      ? const AndroidPushInstallationFence()
      : null,
);
