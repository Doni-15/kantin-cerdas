import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:kantin_cerdas/features/customer/application/customer_stall_detail_cache.dart';
import 'package:kantin_cerdas/features/customer/data/models/customer_models.dart';
import 'package:kantin_cerdas/core/network/kc_api_exception.dart';
import 'stall_probe_fixture.dart';

void main(){
  StallCacheKey key(String id,{int epoch=1})=>(origin:'fixture',account:'A',role:'customer',epoch:epoch,stallId:id);
  CustomerStallDetailDto value(String id)=>CustomerStallDetailDto.fromJson(detail(id));
  test('fresh hit, coalescing, TTL, stale limit and LRU',() async {
    var now=DateTime.utc(2026);
    final cache=CustomerStallDetailCache(clock:()=>now);
    var calls=0;
    final gate=Completer<CustomerStallDetailDto>();
    Future<CustomerStallDetailDto> fetch(){calls++;return gate.future;}
    final a=cache.load(key('A'),fetch,isCurrent:()=>true);
    final b=cache.load(key('A'),fetch,isCurrent:()=>true);
    gate.complete(value('A'));await Future.wait([a,b]);
    await cache.load(key('A'),fetch,isCurrent:()=>true);
    expect(calls,1);
    now=now.add(const Duration(seconds:31));
    expect(cache.peek(key('A')),isNotNull);
    await cache.load(key('A'),fetch,isCurrent:()=>true);
    expect(calls,2);
    now=now.add(const Duration(seconds:121));
    expect(cache.peek(key('A')),isNull);
    for(var i=0;i<11;i++) {
      await cache.load(key('$i'),() async=>value('$i'),isCurrent:()=>true);
    }
    expect(cache.entries,10);
    expect(cache.peek(key('0')),isNull);
    expect(cache.estimatedBytes,lessThanOrEqualTo(CustomerStallDetailCache.maxBytes));
  });
  test('clear fences late cache writes and authorization errors evict',() async {
    final cache=CustomerStallDetailCache();
    final pending=Completer<CustomerStallDetailDto>();
    final future=cache.load(key('A'),()=>pending.future,isCurrent:()=>true);
    cache.clear();
    final check=expectLater(future,throwsA(isA<KcApiException>()));
    pending.complete(value('A'));await check;
    expect(cache.peek(key('A')),isNull);
    await cache.load(key('A'),() async=>value('A'),isCurrent:()=>true);
    await expectLater(cache.load(key('A'),() async=>throw const KcApiException(
      statusCode:403,code:'FORBIDDEN',message:'Denied'),isCurrent:()=>true,force:true),throwsA(isA<KcApiException>()));
    expect(cache.peek(key('A')),isNull);
    expect(cache.peek(key('A',epoch:2)),isNull);
  });
}
