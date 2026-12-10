import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:kantin_cerdas/features/ai/presentation/widgets/bow_wow_chat_widgets.dart';
import 'package:kantin_cerdas/features/customer/presentation/widgets/customer_bottom_nav.dart';
import 'package:kantin_cerdas/features/customer/presentation/widgets/customer_checkout_action_bar.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

Widget _scaledApp(Widget home, ThemeData theme) {
  return MaterialApp(
    theme: theme,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: const TextScaler.linear(2),
        padding: const EdgeInsets.only(top: 24, bottom: 16),
        viewPadding: const EdgeInsets.only(top: 24, bottom: 16),
      ),
      child: child!,
    ),
    home: home,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final fonts = FontLoader('PlusJakartaSans');
    for (final weight in [400, 500, 600]) {
      fonts.addFont(rootBundle.load('assets/fonts/plus-jakarta-$weight.ttf'));
    }
    await fonts.load();
  });

  void setSmallViewport(WidgetTester tester) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 560);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
  }

  testWidgets('center-docked navigation fits 320 dp and 2× text', (
    tester,
  ) async {
    setSmallViewport(tester);
    final semantics = tester.ensureSemantics();

    try {
      CustomerRootTab? selected;
      var openedAssistant = false;
      for (final theme in [KcTheme.light, KcTheme.dark]) {
        await tester.pumpWidget(
          _scaledApp(
            CustomerRootScaffold(
              currentTab: CustomerRootTab.home,
              onSelectTab: (tab) => selected = tab,
              onOpenAssistant: () => openedAssistant = true,
              body: const SizedBox.expand(),
            ),
            theme,
          ),
        );
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        for (final tab in CustomerRootTab.values) {
          final label = find.text(tab.label);
          final text = tester.renderObject<RenderParagraph>(label);
          expect(text.didExceedMaxLines, isFalse, reason: tab.label);
          await tester.tap(label);
          expect(selected, tab);
        }
        await tester.tap(find.byType(FloatingActionButton));
        expect(openedAssistant, isTrue);
      }
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('checkout action wraps and retains its disabled conditions', (
    tester,
  ) async {
    setSmallViewport(tester);
    const action = 'Tambah ke Keranjang';
    var calls = 0;
    Future<void> pumpBar({
      bool busy = false,
      bool disabled = false,
      String? blocker,
    }) => tester.pumpWidget(
      _scaledApp(
        Scaffold(
          bottomNavigationBar: CustomerCheckoutActionBar(
            totalLabel: 'Subtotal (Bayar Tunai)',
            totalAmount: 42000,
            actionLabel: action,
            loadingLabel: 'Menambahkan...',
            isLoading: busy,
            isDisabled: disabled,
            blockerMessage: blocker,
            onAction: () => calls++,
          ),
        ),
        KcTheme.dark,
      ),
    );

    await pumpBar();
    expect(find.text('Rp42.000'), findsOneWidget);
    expect(
      tester.renderObject<RenderParagraph>(find.text(action)).didExceedMaxLines,
      isFalse,
    );
    await tester.tap(find.text(action));
    expect(calls, 1);

    await pumpBar(blocker: 'Menu tidak tersedia.');
    expect(find.text('Menu tidak tersedia.'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await pumpBar(disabled: true);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await pumpBar(busy: true);
    expect(find.text('Menambahkan...'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('long Bow Wow prompts wrap and submit the original text', (
    tester,
  ) async {
    setSmallViewport(tester);
    const prompt = 'Rekomendasi makan siang di bawah Rp15.000';
    String? selected;
    await tester.pumpWidget(
      _scaledApp(
        Scaffold(
          body: SingleChildScrollView(
            child: BowWowEmptyChatState(
              suggestions: const [prompt],
              canSend: true,
              onSelectSuggestion: (value) => selected = value,
            ),
          ),
        ),
        KcTheme.light,
      ),
    );
    final label = find.text(prompt);
    final text = tester.renderObject<RenderParagraph>(label);
    expect(text.didExceedMaxLines, isFalse);
    await tester.tap(label);
    expect(selected, prompt);
    expect(tester.takeException(), isNull);
  });
}
