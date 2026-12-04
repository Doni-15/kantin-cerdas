import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kantin_cerdas/core/network/kc_api_exception.dart';
import 'package:kantin_cerdas/core/session/kc_session_epoch.dart';
import 'package:kantin_cerdas/features/customer/data/repositories/customer_repository.dart';
import 'package:kantin_cerdas/shared/widgets/kc_async_route_loader.dart';
import 'stall_probe_fixture.dart';

void main() {
  test('W0-R08 rejects mismatching stall response', () async {
    final epoch = KcSessionEpoch()..beginSession('fixture');
    final transport = RecordingTransport((_) => ok(detail('A')));
    final http = client(transport,epoch);
    addTearDown(http.close);
    await expectLater(HttpCustomerRepository(http).getStallDetail(
      bearerToken:'fixture',stallId:'B'), throwsA(isA<KcApiException>()));
    expect(transport.requests.single.path.endsWith('/B'), isTrue);
  });
  testWidgets('W0-R09 resource identity change fences pending older result', (tester) async {
    final a=Completer<String>(), b=Completer<String>();
    final epoch=KcSessionEpoch()..beginSession('fixture');
    Widget route(String id, Future<String> Function() load) => ProviderScope(
      overrides:[kcSessionEpochProvider.overrideWithValue(epoch)],
      child:MaterialApp(home:KcAsyncRouteLoader<String>(
        resourceIdentity:id,load:load,loadingMessage:'Loading',
        builder:(_,data,_)=>Scaffold(body:Text(data)))));
    await tester.pumpWidget(route('A',()=>a.future));
    await tester.pumpWidget(route('B',()=>b.future));
    a.complete('stall-A'); await tester.pump();
    expect(find.text('stall-A'),findsNothing);
    b.complete('stall-B'); await tester.pumpAndSettle();
    expect(find.text('stall-B'),findsOneWidget);
    expect(find.text('stall-A'),findsNothing);
  });
  testWidgets('Resource switch clears already-rendered stale detail', (tester) async {
    final epoch = KcSessionEpoch()..beginSession('fixture');
    final b = Completer<String>();
    Widget route(String id, Future<String> Function() load) => ProviderScope(
      overrides: [kcSessionEpochProvider.overrideWithValue(epoch)],
      child: MaterialApp(home: KcAsyncRouteLoader<String>(
        resourceIdentity: id, load: load, loadingMessage: 'Loading',
        builder: (_, data, _) => Scaffold(body: Text(data)),
      )),
    );
    await tester.pumpWidget(route('A', () async => 'stall-A'));
    await tester.pumpAndSettle();
    expect(find.text('stall-A'), findsOneWidget);
    await tester.pumpWidget(route('B', () => b.future));
    expect(find.text('stall-A'), findsNothing);
    b.complete('stall-B');
    await tester.pumpAndSettle();
    expect(find.text('stall-B'), findsOneWidget);
    expect(find.text('stall-A'), findsNothing);
  });
}
