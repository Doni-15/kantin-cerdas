import 'package:kantin_cerdas_backend/src/core/errors/owner_errors.dart';
import 'package:kantin_cerdas_backend/src/core/http/api_response.dart';
import 'package:kantin_cerdas_backend/src/core/http/http_helpers.dart';
import 'package:kantin_cerdas_backend/src/modules/owner/presentation/owner_request_parser.dart';
import 'package:kantin_cerdas_backend/src/modules/owner/presentation/routes/owner_route_context.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

const _ownerOrderStatuses = <String>{
  'menunggu_konfirmasi',
  'diproses',
  'siap_diambil',
  'selesai',
  'dibatalkan',
  'ditolak',
  'gagal_dipenuhi',
  'tidak_diambil',
  'gagal_diambil',
};

void registerOwnerOrderRoutes(
    Router router, {
      required OwnerRouteContext context,
    }) {
  // GET /orders
  // Mengambil daftar pesanan berdasarkan scope, status, dan pencarian.
  router.get('/orders', (Request request) async {
    final owner = await context.requireOwner(request);
    final params = request.url.queryParameters;

    final scope = params['scope'] ?? 'active';

    if (scope != 'active' && scope != 'history') {
      throw const OwnerFailure(OwnerFailureCode.invalidInput);
    }

    final statusValue = params['status'];

    if (statusValue != null &&
        !_ownerOrderStatuses.contains(statusValue)) {
      throw const OwnerFailure(OwnerFailureCode.invalidInput);
    }

    final limit = int.tryParse(
      params['limit'] ?? '30',
      radix: 10,
    );

    final offset = int.tryParse(
      params['offset'] ?? '0',
      radix: 10,
    );

    if (limit == null ||
        limit < 1 ||
        limit > 100 ||
        offset == null ||
        offset < 0) {
      throw const OwnerFailure(OwnerFailureCode.invalidInput);
    }

    final query = _readQueryText(
      params['q'] ?? '',
      maxLength: 120,
    );

    return ApiResponse.success(
      data: await context.service.listOrders(
        owner.id,
        scope: scope,
        status: statusValue,
        query: query,
        limit: limit,
        offset: offset,
      ),
      headers: noStoreHeaders,
    );
  });

  // GET /orders/lookup
  // Mencari pesanan menggunakan nomor pesanan.
  // Route harus didaftarkan sebelum /orders/<id>.
  router.get('/orders/lookup', (Request request) async {
    final owner = await context.requireOwner(request);

    final code = _readQueryText(
      request.url.queryParameters['code'] ?? '',
      maxLength: 64,
    );

    if (code.isEmpty) {
      throw const OwnerFailure(OwnerFailureCode.invalidInput);
    }

    return ApiResponse.success(
      data: await context.service.lookupOrder(
        owner.id,
        orderNumber: code,
      ),
      headers: noStoreHeaders,
    );
  });

  // GET /orders/<id>
  // Mengambil detail pesanan.
  router.get('/orders/<id>', (Request request, String id) async {
    final owner = await context.requireOwner(request);

    return ApiResponse.success(
      data: await context.service.getOrder(
        owner.id,
        orderId: requireOwnerUuid(id),
      ),
      headers: noStoreHeaders,
    );
  });

  // POST /orders/<id>/accept
  // Menerima pesanan.
  router.post('/orders/<id>/accept', (Request request, String id) {
    return _transitionOwnerOrder(
      request,
      context: context,
      orderId: id,
      action: 'accept',
    );
  });

  // POST /orders/<id>/reject
  // Menolak pesanan dengan alasan.
  router.post('/orders/<id>/reject', (Request request, String id) {
    return _transitionOwnerOrder(
      request,
      context: context,
      orderId: id,
      action: 'reject',
      requiresReason: true,
    );
  });

  // POST /orders/<id>/ready
  // Menandai pesanan siap diambil.
  router.post('/orders/<id>/ready', (Request request, String id) {
    return _transitionOwnerOrder(
      request,
      context: context,
      orderId: id,
      action: 'ready',
    );
  });

  // POST /orders/<id>/fail-fulfillment
  // Menandai pesanan gagal dipenuhi dengan alasan.
  router.post('/orders/<id>/fail-fulfillment', (
      Request request,
      String id,
      ) {
    return _transitionOwnerOrder(
      request,
      context: context,
      orderId: id,
      action: 'fail_fulfillment',
      requiresReason: true,
    );
  });

  // POST /orders/<id>/complete
  // Menyelesaikan pesanan dengan dua konfirmasi.
  router.post('/orders/<id>/complete', (Request request, String id) {
    return _transitionOwnerOrder(
      request,
      context: context,
      orderId: id,
      action: 'complete',
      requiresConfirmation: true,
    );
  });

  // POST /orders/<id>/not-picked-up
  // Menandai pesanan tidak diambil.
  router.post('/orders/<id>/not-picked-up', (Request request, String id) {
    return _transitionOwnerOrder(
      request,
      context: context,
      orderId: id,
      action: 'not_picked_up',
    );
  });

  // POST /orders/<id>/fail-pickup
  // Menandai gagal diambil dengan alasan.
  router.post('/orders/<id>/fail-pickup', (Request request, String id) {
    return _transitionOwnerOrder(
      request,
      context: context,
      orderId: id,
      action: 'fail_pickup',
      requiresReason: true,
    );
  });
}

/// Menangani seluruh perubahan status pesanan Owner.
Future<Response> _transitionOwnerOrder(
    Request request, {
      required OwnerRouteContext context,
      required String orderId,
      required String action,
      bool requiresReason = false,
      bool requiresConfirmation = false,
    }) async {
  final owner = await context.requireOwner(request);

  final normalizedOrderId = requireOwnerUuid(orderId);

  final Map<String, Object?> body;

  if (requiresReason || requiresConfirmation) {
    body = await readOwnerJsonBody(request);
  } else {
    body = const <String, Object?>{};
  }

  final reason = requiresReason
      ? readRequiredReason(body)
      : null;

  final cashReceived = requiresConfirmation
      ? readBoolField(
    body,
    'cash_received',
    defaultValue: false,
  )
      : false;

  final foodHandedOver = requiresConfirmation
      ? readBoolField(
    body,
    'food_handed_over',
    defaultValue: false,
  )
      : false;

  return ApiResponse.success(
    data: await context.service.transitionOrder(
      owner.id,
      orderId: normalizedOrderId,
      action: action,
      reason: reason,
      cashReceived: cashReceived,
      foodHandedOver: foodHandedOver,
    ),
    headers: noStoreHeaders,
  );
}

/// Memvalidasi parameter pencarian pesanan.
String _readQueryText(
    String value, {
      required int maxLength,
    }) {
  final trimmed = value.trim();

  if (trimmed.runes.length > maxLength ||
      hasStrictControlChars(trimmed)) {
    throw const OwnerFailure(OwnerFailureCode.invalidInput);
  }

  return trimmed;
}
