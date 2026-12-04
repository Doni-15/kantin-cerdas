import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kantin_cerdas/core/network/kc_http_client.dart';
import 'package:kantin_cerdas/core/session/kc_session_epoch.dart';
import 'package:kantin_cerdas/features/customer/application/customer_orders_controller.dart';
import 'package:kantin_cerdas/features/customer/data/repositories/customer_repository.dart';
import 'stall_probe_fixture.dart';

void main(){
  test('authoritative burst during in-flight request requests one trailing refresh per scope',()async{
    final epoch=KcSessionEpoch()..beginSession('fixture');
    final gates=<Completer<KcHttpResponse>>[];
    final transport=RecordingTransport((uri){final c=Completer<KcHttpResponse>();gates.add(c);return c.future;});
    final http=client(transport,epoch);
    final container=ProviderContainer(overrides:[
      kcSessionEpochProvider.overrideWithValue(epoch),
      customerRepositoryProvider.overrideWithValue(HttpCustomerRepository(http))]);
    addTearDown(container.dispose);addTearDown(http.close);
    final ctrl=container.read(customerOrdersControllerProvider.notifier);
    final a=ctrl.ensureActiveLoaded(bearerToken:'fixture');
    final b=ctrl.ensureActiveLoaded(bearerToken:'fixture');
    final c=ctrl.loadActive(bearerToken:'fixture');
    final d=ctrl.loadActive(bearerToken:'fixture');
    await Future<void>.delayed(Duration.zero);
    expect(gates.length,1);
    gates[0].complete(ok(emptyOrders));
    await Future<void>.delayed(Duration.zero);
    expect(gates.length,2);
    gates[1].complete(ok(emptyOrders));
    await Future.wait([a,b,c,d]);
    expect(transport.requests.length,2);
    await ctrl.ensureActiveLoaded(bearerToken:'fixture');
    expect(transport.requests.length,2);
  });
}
