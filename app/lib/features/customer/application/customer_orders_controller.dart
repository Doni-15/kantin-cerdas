import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:kantin_cerdas/core/network/kc_api_exception.dart';
import 'package:kantin_cerdas/core/session/kc_session_epoch.dart';
import 'package:kantin_cerdas/features/auth/application/auth_session_access.dart';
import 'package:kantin_cerdas/features/customer/application/customer_state.dart';
import 'package:kantin_cerdas/features/customer/data/repositories/customer_repository.dart';

class _OrdersFlight {
  _OrdersFlight(this.token);
  String token;
  bool trailing=false;
  final completion=Completer<void>();
}

class CustomerOrdersController extends Notifier<CustomerOrdersState> {
  DateTime? _activeLoadedAt;
  DateTime? _historyLoadedAt;
  final _flights=<({int epoch,String scope}),_OrdersFlight>{};
  int _generation=0;

  @override
  CustomerOrdersState build() {
    _generation++;
    _flights.clear();
    _activeLoadedAt = null;
    _historyLoadedAt = null;
    return const CustomerOrdersState();
  }

  CustomerRepository get _repo => ref.read(customerRepositoryProvider);

  Future<void> ensureActiveLoaded({
    Duration staleAfter = const Duration(seconds: 20),
    String? bearerToken,
  }) async {
    final loadedAt = _activeLoadedAt;
    if (loadedAt != null &&
        state.hasLoadedActive &&
        state.errorMessage == null &&
        DateTime.now().difference(loadedAt) < staleAfter) {
      return;
    }
    await _refresh('active',bearerToken:bearerToken,authoritative:false);
  }

  Future<void> ensureHistoryLoaded({
    Duration staleAfter = const Duration(seconds: 20),
    String? bearerToken,
  }) async {
    final loadedAt = _historyLoadedAt;
    if (loadedAt != null &&
        state.hasLoadedHistory &&
        state.errorMessage == null &&
        DateTime.now().difference(loadedAt) < staleAfter) {
      return;
    }
    await _refresh('history',bearerToken:bearerToken,authoritative:false);
  }

  Future<void> loadActive({String? bearerToken}) =>
      _refresh('active',bearerToken:bearerToken,authoritative:true);
  Future<void> loadHistory({String? bearerToken}) =>
      _refresh('history',bearerToken:bearerToken,authoritative:true);

  Future<void> _refresh(String scope,{String? bearerToken,required bool authoritative}) {
    final epoch=ref.read(kcSessionEpochProvider);
    final token=bearerToken??readAuthBearer(ref);
    if(epoch.isTerminating || token==null || token.isEmpty)return Future.value();
    final key=(epoch:epoch.current,scope:scope);
    final pending=_flights[key];
    if(pending!=null) {
      if(authoritative) {
        pending.trailing=true;
        pending.token=token;
      }
      return pending.completion.future;
    }
    final flight=_OrdersFlight(token);
    _flights[key]=flight;
    final generation=_generation;
    unawaited(_drain(key,flight,generation));
    return flight.completion.future;
  }

  Future<void> _drain(({int epoch,String scope}) key,_OrdersFlight flight,int generation) async {
    bool current()=>_generation==generation && isAuthEpochActive(ref,key.epoch);
    try {
      do {
        flight.trailing=false;
        if(!current())return;
        final active=key.scope=='active';
        state=active?state.copyWith(isLoadingActive:true,errorMessage:null)
            :state.copyWith(isLoadingHistory:true,errorMessage:null);
        try {
          final res=await _repo.listOrders(bearerToken:flight.token,scope:key.scope);
          if(!current())return;
          if(active) {
            _activeLoadedAt=DateTime.now();
            state=state.copyWith(activeOrders:res.items,isLoadingActive:false,hasLoadedActive:true);
          } else {
            _historyLoadedAt=DateTime.now();
            state=state.copyWith(historyOrders:res.items,isLoadingHistory:false,hasLoadedHistory:true);
          }
        } catch(error) {
          if(!current())return;
          final message=error is KcApiException?error.safeUserMessage:'Gagal memuat pesanan. Coba lagi.';
          if(active) {
            _activeLoadedAt=null;
            state=state.copyWith(isLoadingActive:false,errorMessage:message);
          } else {
            _historyLoadedAt=null;
            state=state.copyWith(isLoadingHistory:false,errorMessage:message);
          }
        }
      } while(flight.trailing && current());
    } finally {
      if(identical(_flights[key],flight))_flights.remove(key);
      if(!flight.completion.isCompleted)flight.completion.complete();
    }
  }

  Future<CustomerOrderDetailDto?> cancelOrder(
    String orderId, {
    String? bearerToken,
  }) async {
    final epoch = ref.read(kcSessionEpochProvider);
    if (epoch.isTerminating || state.cancellingOrderIds.contains(orderId)) {
      return null;
    }
    final token = bearerToken ?? readAuthBearer(ref);
    if (token == null || token.isEmpty) return null;
    final capturedEpoch = epoch.current;
    state = state.copyWith(
      cancellingOrderIds: {...state.cancellingOrderIds, orderId},
      errorMessage: null,
    );
    try {
      final updated = await _repo.cancelOrder(
        bearerToken: token,
        orderId: orderId,
      );
      if (!isAuthEpochActive(ref, capturedEpoch)) return null;
      await Future.wait([
        loadActive(bearerToken: token),
        loadHistory(bearerToken: token),
      ]);
      if (!isAuthEpochActive(ref, capturedEpoch)) return null;
      final nextCancelling = {...state.cancellingOrderIds}..remove(orderId);
      state = state.copyWith(cancellingOrderIds: nextCancelling);
      return updated;
    } on KcApiException catch (error) {
      if (!isAuthEpochActive(ref, capturedEpoch)) return null;
      final nextCancelling = {...state.cancellingOrderIds}..remove(orderId);
      state = state.copyWith(
        cancellingOrderIds: nextCancelling,
        errorMessage: error.safeUserMessage,
      );
      return null;
    } catch (_) {
      if (!isAuthEpochActive(ref, capturedEpoch)) return null;
      final nextCancelling = {...state.cancellingOrderIds}..remove(orderId);
      state = state.copyWith(
        cancellingOrderIds: nextCancelling,
        errorMessage: 'Gagal membatalkan pesanan. Coba lagi.',
      );
      return null;
    }
  }
}

final customerOrdersControllerProvider =
    NotifierProvider<CustomerOrdersController, CustomerOrdersState>(
      CustomerOrdersController.new,
    );
