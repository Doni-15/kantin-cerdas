import 'package:kantin_cerdas_backend/src/modules/notifications/domain/fcm_transport.dart';
import 'package:kantin_cerdas_backend/src/modules/notifications/domain/notification_models.dart';

typedef FakeFcmHandler = FcmSendResult Function(FcmMessagePayload payload);

/// Transport palsu deterministik untuk pengujian lokal dan QA tanpa kredensial Firebase.
class FakeFcmTransport implements FcmTransport {
  FakeFcmTransport({this._onSend});

  final FakeFcmHandler? _onSend;
  final List<FcmMessagePayload> sentPayloads = <FcmMessagePayload>[];
  var _counter = 0;

  @override
  bool get isLiveEnabled => true;

  @override
  Future<FcmSendResult> send(FcmMessagePayload payload) async {
    sentPayloads.add(payload);
    final custom = _onSend;
    if (custom != null) {
      return custom(payload);
    }
    _counter++;
    return FcmSendResult.sent('projects/local-fake/messages/$_counter');
  }

  @override
  void close() {}
}
