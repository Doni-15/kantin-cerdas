import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kantin_cerdas/core/config/app_config.dart';
import 'package:kantin_cerdas/core/network/kc_api_exception.dart';
import 'package:kantin_cerdas/core/router/kc_role_router.dart';
import 'package:kantin_cerdas/features/auth/application/auth_controller.dart';
import 'package:kantin_cerdas/features/customer/data/models/customer_models.dart';

typedef StallCacheKey = ({String origin, String account, String role, int epoch, String stallId});

class StallSnapshot {
  const StallSnapshot(this.detail, this.loadedAt);
  final CustomerStallDetailDto detail;
  final DateTime loadedAt;
}

/// Khusus tampilan detail Customer; tidak pernah menjadi sumber otoritatif state keranjang atau checkout.
class CustomerStallDetailCache {
  CustomerStallDetailCache({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;
  static const freshAge = Duration(seconds: 30);
  static const maxAge = Duration(seconds: 120);
  static const maxEntries = 10;
  static const maxBytes = 1024 * 1024;
  final DateTime Function() _clock;
  final _entries = <StallCacheKey, StallSnapshot>{};
  final _pending = <StallCacheKey,Future<StallSnapshot>>{};
  int _generation = 0;
  int get entries => _entries.length;
  int get estimatedBytes => _entries.values.fold(0, (n,s)=>n+_estimate(s.detail));

  StallSnapshot? peek(StallCacheKey key) {
    final value = _entries.remove(key);
    if (value == null || _clock().difference(value.loadedAt) >= maxAge) return null;
    _entries[key] = value;
    return value;
  }
  bool fresh(StallSnapshot value) => _clock().difference(value.loadedAt) < freshAge;

  Future<StallSnapshot> load(StallCacheKey key,
      Future<CustomerStallDetailDto> Function() fetch,
      {required bool Function() isCurrent, bool force = false}) {
    if (!isCurrent()) return Future.error(KcApiException.invalidResponse());
    final pending = _pending[key];
    if (pending != null) return pending;
    final old = peek(key);
    if (!force && old != null && fresh(old)) return Future.value(old);
    final generation = _generation;
    late final Future<StallSnapshot> request;
    request = Future.sync(fetch).then((detail) {
      if (generation != _generation || !isCurrent() || detail.stall.id != key.stallId ||
          detail.menus.any((m)=>m.stallId.isNotEmpty && m.stallId != key.stallId)) {
        throw KcApiException.invalidResponse();
      }
      final data = CustomerStallDetailDto(stall:detail.stall,
        schedules:List.unmodifiable(detail.schedules), categories:List.unmodifiable(detail.categories),
        menus:List.unmodifiable(detail.menus));
      final snapshot = StallSnapshot(data,_clock());
      _entries.remove(key);
      if (_estimate(data) <= maxBytes) {
        _entries[key]=snapshot;
        while (_entries.length > maxEntries || estimatedBytes > maxBytes) {
          _entries.remove(_entries.keys.first);
        }
      }
      return snapshot;
    }).catchError((Object error, StackTrace stack) {
      if (generation == _generation && error is KcApiException &&
          ({401,403,404}.contains(error.statusCode) || error.code == 'INVALID_RESPONSE')) {
        _entries.remove(key);
      }
      Error.throwWithStackTrace(error,stack);
    }).whenComplete(() {
      if (identical(_pending[key],request)) _pending.remove(key);
    });
    if (_pending.length < maxEntries) _pending[key]=request;
    return request;
  }
  void clear() {
    _generation++;
    _entries.clear();
    _pending.clear();
  }
  // Conservative approximate heap accounting, not an exact VM measurement.
  int _estimate(CustomerStallDetailDto d) {
    int bytes(String s) => s.length*4;
    var total=1024+bytes(d.stall.id)+bytes(d.stall.name)+bytes(d.stall.description)+bytes(d.stall.block);
    for(final m in d.menus) {
      total+=512+bytes(m.id)+bytes(m.stallId)+bytes(m.name)+bytes(m.description)+bytes(m.categoryName)
          +bytes(m.categoryId??'')+bytes(m.stallName??'')+bytes(m.block??'');
    }
    for(final c in d.categories) { total+=256+bytes(c.name)+bytes(c.id); }
    return total+d.schedules.length*256;
  }
}

final customerStallDetailCacheProvider = Provider<CustomerStallDetailCache>((ref) {
  ref.watch(authControllerProvider.select((s)=>(s.account?.id,s.account?.role)));
  ref.watch(kcOwnerInCustomerModeProvider);
  ref.watch(kcAppConfigProvider);
  final cache=CustomerStallDetailCache();
  ref.onDispose(cache.clear);
  return cache;
});
