import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:kantin_cerdas/core/config/app_config.dart';
import 'package:kantin_cerdas/core/network/kc_http_client.dart';
import 'package:kantin_cerdas/core/network/kc_request_deduplicator.dart';
import 'package:kantin_cerdas/core/session/kc_session_epoch.dart';

KcHttpResponse ok(Object? data) => KcHttpResponse(
  statusCode: 200, headers: const {'content-type': 'application/json'},
  bodyBytes: Uint8List.fromList(utf8.encode(jsonEncode({'success': true,'data':data}))),
);

Map<String,Object?> detail(String id) => {
  'stall': {'id': id, 'name': 'Fixture $id','block':'A','is_open':true},
  'schedules': [], 'categories': [],
  'menus': [{'id':'menu-$id','stall_id':id,'name':'Menu $id','price':10000,
    'is_available':true,'is_listed':true}],
};

const emptyOrders = {'items': <Object?>[], 'has_more': false};

class RecordingTransport implements KcHttpTransport {
  RecordingTransport(this.handler);
  final FutureOr<KcHttpResponse> Function(Uri) handler;
  final List<Uri> requests = [];
  @override
  Future<KcHttpResponse> send({required String method,required Uri uri,
    required Map<String,String> headers, Uint8List? body,required Duration timeout}) async {
    requests.add(uri);
    return handler(uri);
  }
  @override
  void close() {}
}

KcHttpClient client(RecordingTransport transport, KcSessionEpoch epoch) => KcHttpClient(
  config: const KcAppConfig(apiBaseUrl:'https://wave0.invalid',supabaseUrl:'',
      authGoogleEnabled:false),
  transport: transport, sessionEpoch: epoch, deduplicator: KcRequestDeduplicator(),
);

Map<String,Object?> legacy({String status='catalog_fallback', String? reason='provider_disabled',
  bool fallback=true,int left=10, bool withQuota=true}) => {
  'status':status,'reply':'Synthetic catalog response','recommendations':<Object?>[],
  'is_general_culinary':false,'is_verified_catalog_data':true,
  'has_uncertainty_notice':false,'fallback_used':fallback,
  'fallback_reason':reason,'applied_max_budget':20000,'provider_enabled':true,
  'provider_model':'gemini-3.5-flash-lite',
  'quota':withQuota ? {'jakarta_date':'2026-12-04','daily_limit':10,'used_today':10-left,
    'remaining_today':left,'reset_schedule':'00:00 WIB (Asia/Jakarta)',
    'project_cap_configured':true,'project_quota_known':true,'project_remaining_today':50} : null,
  'transaction_capabilities':{'can_modify_cart':false,'can_checkout':false,'action':'view_detail_only'},
};
