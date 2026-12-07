import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kantin_cerdas/features/ai/application/ai_state.dart';
import 'package:kantin_cerdas/features/ai/presentation/pages/food_assistant_page.dart';
import 'package:kantin_cerdas/features/ai/presentation/widgets/bow_wow_chat_widgets.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

Widget _wrap(Widget child, {ThemeData? theme}) => MaterialApp(
  theme: theme ?? KcTheme.light,
  home: Scaffold(body: child),
);

AiMenuRecommendationDto _sampleRecommendation({
  String id = 'menu-md-1',
  String name = 'Nasi Goreng Ayam',
}) {
  return AiMenuRecommendationDto(
    id: id,
    name: name,
    description: 'Nasi goreng hangat dengan telur',
    category: 'Makanan Berat',
    price: 15000,
    hasPhoto: false,
    isAvailable: true,
    isOrderable: true,
    availabilityLabel: 'Tersedia · Kantin Buka',
    stall: const AiStallSummaryDto(
      id: 'stall-1',
      name: 'Kantin Bu Sari',
      campus: 'Kampus Utama',
      block: 'Blok A',
      waitMinutes: 10,
      isOpen: true,
      ownerIsActive: true,
    ),
  );
}

List<({String text, TextStyle? style})> _collectLeafTextSpans(
  WidgetTester tester,
  Finder scope,
) {
  final results = <({String text, TextStyle? style})>[];

  void walk(InlineSpan span, TextStyle? inherited) {
    if (span is TextSpan) {
      final merged = inherited != null
          ? inherited.merge(span.style)
          : span.style;
      if (span.text != null && span.text!.isNotEmpty) {
        results.add((text: span.text!, style: merged));
      }
      final children = span.children;
      if (children != null) {
        for (final child in children) {
          walk(child, merged);
        }
      }
    }
  }

  for (final widget in tester.widgetList<Text>(
    find.descendant(of: scope, matching: find.byType(Text)),
  )) {
    if (widget.textSpan != null) {
      walk(widget.textSpan!, widget.style);
    } else if (widget.data != null && widget.data!.isNotEmpty) {
      results.add((text: widget.data!, style: widget.style));
    }
  }
  return results;
}

class _SpyAssetBundle extends CachingAssetBundle {
  final List<String> loadedKeys = <String>[];

  @override
  Future<ByteData> load(String key) {
    loadedKeys.add(key);
    return Future<ByteData>.error(
      FlutterError('Blocked asset load in test: $key'),
    );
  }

  @override
  Future<ImmutableBuffer> loadBuffer(String key) {
    loadedKeys.add(key);
    return Future<ImmutableBuffer>.error(
      FlutterError('Blocked asset buffer load in test: $key'),
    );
  }
}

void main() {
  final now = DateTime.utc(2026, 12, 7, 5, 0);

  group('BowWowChatBubble — Assistant Markdown Rendering Hotfix', () {
    testWidgets(
      'merender bold, italic, kombinasi bold-italic, inline code, headings, paragraphs, dan line breaks pada pesan Assistant tanpa mutasi data asli',
      (tester) async {
        const rawMarkdown = '''
# Judul Utama
## Subjudul Menu
### Detail Singkat

Paragraf pertama dengan **teks tebal**, *teks miring*, ***tebal miring***, dan kode `Rp15.000`.

Baris satu
Baris dua
''';
        final message = AiChatMessage(
          id: 'a-fmt',
          sender: AiMessageSender.assistant,
          text: rawMarkdown,
          createdAt: now,
        );

        await tester.pumpWidget(
          _wrap(
            BowWowChatBubble(message: message, onOpenMenuDetail: (_) {}),
            theme: KcTheme.light,
          ),
        );

        // Isi respons asli tersimpan tidak boleh berubah.
        expect(message.text, rawMarkdown);

        // Menggunakan MarkdownBody non-scrollable.
        final mdFinder = find.byType(MarkdownBody);
        expect(mdFinder, findsOneWidget);
        final mdWidget = tester.widget<MarkdownBody>(mdFinder);
        expect(mdWidget.shrinkWrap, isTrue);
        expect(mdWidget.softLineBreak, isTrue);
        expect(mdWidget.onTapLink, isNull);

        final spans = _collectLeafTextSpans(tester, mdFinder);
        final combinedText = spans.map((e) => e.text).join('\n');

        // Sintaks mentah tidak tampil sebagai teks mentah.
        expect(combinedText, isNot(contains('**')));
        expect(combinedText, isNot(contains('*teks miring*')));
        expect(combinedText, isNot(contains('# Judul')));
        expect(combinedText, isNot(contains('`Rp15.000`')));

        // Verifikasi bold, italic, bold+italic, dan inline code styles.
        final boldSpan = spans.firstWhere((e) => e.text == 'teks tebal');
        expect(boldSpan.style?.fontWeight, FontWeight.w700);

        final italicSpan = spans.firstWhere((e) => e.text == 'teks miring');
        expect(italicSpan.style?.fontStyle, FontStyle.italic);

        final boldItalicSpan = spans.firstWhere(
          (e) => e.text == 'tebal miring',
        );
        expect(boldItalicSpan.style?.fontWeight, FontWeight.w700);
        expect(boldItalicSpan.style?.fontStyle, FontStyle.italic);

        final codeSpan = spans.firstWhere((e) => e.text == 'Rp15.000');
        expect(codeSpan.style?.fontFamily, 'monospace');
        expect(
          codeSpan.style?.backgroundColor,
          KcColors.light.surfaceContainerHigh,
        );

        // Verifikasi hierarki heading sesuai KcTypography.
        final h1Span = spans.firstWhere((e) => e.text == 'Judul Utama');
        final h2Span = spans.firstWhere((e) => e.text == 'Subjudul Menu');
        final h3Span = spans.firstWhere((e) => e.text == 'Detail Singkat');
        expect(h1Span.style?.fontSize, 18);
        expect(h2Span.style?.fontSize, 16);
        expect(h3Span.style?.fontSize, 14);
        expect(h1Span.style?.fontWeight, FontWeight.w600);

        // Verifikasi soft line break (\n tetap dipertahankan sebagai baris baru).
        expect(
          spans.any((e) => e.text.contains('Baris satu\nBaris dua')),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('merender bullet list dan numbered list dengan benar', (
      tester,
    ) async {
      const listMarkdown = '''
Pilihan populer:
* **Nasi Goreng** di Kantin Bu Sari
- *Mie Ayam* di Kantin Bu Ani

Cara pesan:
1. Cek detail menu
2. Ambil dan bayar tunai
''';
      await tester.pumpWidget(
        _wrap(
          BowWowChatBubble(
            message: AiChatMessage(
              id: 'a-list',
              sender: AiMessageSender.assistant,
              text: listMarkdown,
              createdAt: now,
            ),
            onOpenMenuDetail: (_) {},
          ),
        ),
      );

      final mdFinder = find.byType(MarkdownBody);
      expect(mdFinder, findsOneWidget);
      expect(find.text('•'), findsNWidgets(2));
      expect(find.text('1.'), findsOneWidget);
      expect(find.text('2.'), findsOneWidget);

      final spans = _collectLeafTextSpans(tester, mdFinder);
      final nasiGoreng = spans.firstWhere((e) => e.text == 'Nasi Goreng');
      expect(nasiGoreng.style?.fontWeight, FontWeight.w700);
      final mieAyam = spans.firstWhere((e) => e.text == 'Mie Ayam');
      expect(mieAyam.style?.fontStyle, FontStyle.italic);

      expect(find.textContaining('* **Nasi'), findsNothing);
      expect(find.textContaining('- *Mie'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'plain text tetap tampil normal dan pesan Customer tetap plain text (tidak diparse Markdown)',
      (tester) async {
        const customerRaw = '**jangan bold** *jangan italic* - bukan list `kode`';
        const assistantPlain =
            'Halo! Kantin Bu Sari di Blok A sedang buka sekarang.';

        await tester.pumpWidget(
          _wrap(
            Column(
              children: [
                BowWowChatBubble(
                  message: AiChatMessage(
                    id: 'u-raw',
                    sender: AiMessageSender.user,
                    text: customerRaw,
                    createdAt: now,
                  ),
                  onOpenMenuDetail: (_) {},
                ),
                BowWowChatBubble(
                  message: AiChatMessage(
                    id: 'a-plain',
                    sender: AiMessageSender.assistant,
                    text: assistantPlain,
                    createdAt: now,
                  ),
                  onOpenMenuDetail: (_) {},
                ),
              ],
            ),
          ),
        );

        // Hanya 1 MarkdownBody (hanya milik Assistant, bukan Customer).
        expect(find.byType(MarkdownBody), findsOneWidget);
        // Pesan Customer menampilkan sintaks Markdown mentah persis apa adanya.
        expect(find.text(customerRaw), findsOneWidget);
        // Pesan Assistant plain text tetap terbaca utuh.
        expect(find.text(assistantPlain), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'pesan historis (server JSON & cache lokal) mendukung Markdown dan tetap mempertahankan recommendation cards',
      (tester) async {
        final serverHistorical = AiChatMessage.tryFromServerJson({
          'id': 'hist-srv-1',
          'role': 'assistant',
          'content': 'Rekomendasi **hemat**:\n* *Nasi Goreng Ayam* (`Rp15.000`)',
          'created_at': '2026-12-06T05:00:00Z',
          'turn_index': 1,
          'recommendations': [_sampleRecommendation().toJson()],
        })!;

        final localHistorical = AiChatMessage.tryFromJson({
          'id': 'hist-loc-2',
          'sender': 'assistant',
          'text': '1. Coba **Kantin Blok A**',
          'created_at': '2026-12-06T06:00:00Z',
        })!;

        String? openedMenuId;
        await tester.pumpWidget(
          MaterialApp(
            theme: KcTheme.light,
            home: FoodAssistantPage(
              aiState: AiAssistantState(
                conversationId: 'c-hist',
                activeConversationTitle: 'Riwayat Markdown',
                messages: [serverHistorical, localHistorical],
              ),
              onSendMessage: (_) async => true,
              onOpenMenuDetail: (rec) => openedMenuId = rec.id,
              clock: () => now,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(MarkdownBody), findsNWidgets(2));
        expect(find.text('•'), findsOneWidget);
        expect(find.text('1.'), findsOneWidget);
        expect(find.textContaining('**hemat**'), findsNothing);
        expect(find.textContaining('Snapshot saat percakapan'), findsOneWidget);

        // Recommendation card & aksi Lihat Detail tetap bekerja.
        await tester.tap(find.widgetWithText(TextButton, 'Lihat Detail'));
        await tester.pumpAndSettle();
        expect(openedMenuId, 'menu-md-1');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'memblokir seluruh sumber gambar Markdown (HTTP, HTTPS, file, resource/asset, data URI, malformed URI) tanpa Image widget, network request, pembacaan file, atau asset load',
      (tester) async {
        var httpClientCalls = 0;
        final createdFiles = <String>[];
        final spyAssets = _SpyAssetBundle();

        const imagesMarkdown = '''
Cek semua sumber gambar:
![Foto HTTP](http://example.com/http-image.png)
![Foto HTTPS](https://example.com/https-tracker.png)
![Foto File URI](file:///etc/passwd)
![Foto Path Absolut](/etc/hosts)
![Foto Path Relatif](assets/secret.png)
![Foto Resource](resource:assets/images/logos/app_logo.png)
![Foto Data Image](data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=)
![Foto Data Text](data:text/plain;base64,SGVsbG8=)
![Foto Malformed 1](http://[::1:bad)
![Foto Malformed 2](:://invalid[uri)
![](https://example.com/no-alt.png)
''';

        await HttpOverrides.runZoned(
          () async {
            await IOOverrides.runZoned(
              () async {
                await tester.pumpWidget(
                  DefaultAssetBundle(
                    bundle: spyAssets,
                    child: _wrap(
                      BowWowChatBubble(
                        message: AiChatMessage(
                          id: 'a-img-sec',
                          sender: AiMessageSender.assistant,
                          text: imagesMarkdown,
                          createdAt: now,
                        ),
                        onOpenMenuDetail: (_) {},
                      ),
                    ),
                  ),
                );
                await tester.pumpAndSettle();
              },
              createFile: (path) {
                createdFiles.add(path);
                return File(path);
              },
            );
          },
          createHttpClient: (_) {
            httpClientCalls++;
            throw StateError('Network request must never be triggered');
          },
        );

        expect(find.byType(Image), findsNothing);
        expect(httpClientCalls, 0);
        expect(createdFiles, isEmpty);
        expect(spyAssets.loadedKeys, isEmpty);

        // Fallback teks alt aman tetap terbaca untuk URI yang valid.
        expect(find.text('Foto HTTP'), findsOneWidget);
        expect(find.text('Foto HTTPS'), findsOneWidget);
        expect(find.text('Foto File URI'), findsOneWidget);
        expect(find.text('Foto Resource'), findsOneWidget);
        expect(find.text('Foto Data Image'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'menonaktifkan pembukaan tautan tidak terkontrol dan tidak mengeksekusi HTML aktif',
      (tester) async {
        final launcherCalls = <MethodCall>[];
        const channels = <String>[
          'plugins.flutter.io/url_launcher',
          'plugins.flutter.io/url_launcher_android',
          'plugins.flutter.io/url_launcher_ios',
          'plugins.flutter.io/url_launcher_linux',
          'plugins.flutter.io/url_launcher_macos',
          'plugins.flutter.io/url_launcher_windows',
        ];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        for (final name in channels) {
          messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
            launcherCalls.add(call);
            return true;
          });
        }
        addTearDown(() {
          for (final name in channels) {
            messenger.setMockMethodCallHandler(MethodChannel(name), null);
          }
        });

        var httpClientCalls = 0;
        const unsafeMarkdown = '''
Lihat [Promo Eksternal](https://evil.example/phish) atau [Skrip](javascript:alert(1)).

Autolink: https://autolink.example/open

[![Banner Promo](https://evil.example/banner.png)](https://evil.example/click)

<script>alert("xss")</script>

<img src="https://evil.example/html-pixel.png" onerror="alert(1)" />

Teks inline <b>bukan html aktif</b> <a href="https://evil.example">aman</a>.
''';

        await HttpOverrides.runZoned(
          () async {
            await tester.pumpWidget(
              _wrap(
                BowWowChatBubble(
                  message: AiChatMessage(
                    id: 'a-link-html',
                    sender: AiMessageSender.assistant,
                    text: unsafeMarkdown,
                    createdAt: now,
                  ),
                  onOpenMenuDetail: (_) {},
                ),
              ),
            );
            await tester.pumpAndSettle();

            // Ketuk seluruh varian tautan & linked image — tidak boleh membuka URL apapun.
            await tester.tap(find.textContaining('Promo Eksternal'));
            await tester.tap(find.textContaining('Skrip'));
            await tester.tap(find.textContaining('autolink.example'));
            await tester.tap(find.textContaining('Banner Promo'));
            await tester.pumpAndSettle();
          },
          createHttpClient: (_) {
            httpClientCalls++;
            throw StateError('Network request must never be triggered');
          },
        );

        final mdWidget = tester.widget<MarkdownBody>(find.byType(MarkdownBody));
        expect(mdWidget.onTapLink, isNull);
        expect(find.byType(Image), findsNothing);
        expect(httpClientCalls, 0);
        expect(launcherCalls, isEmpty);

        // Gaya tautan tidak berwarna biru klik bawaan browser.
        final spans = _collectLeafTextSpans(tester, find.byType(MarkdownBody));
        final linkSpan = spans.firstWhere((e) => e.text == 'Promo Eksternal');
        expect(linkSpan.style?.color, KcColors.light.onSurface);
        expect(linkSpan.style?.decoration, TextDecoration.none);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'menangani Markdown tidak lengkap atau tidak valid tanpa crash',
      (tester) async {
        const malformedCases = <String>[
          '**bold tanpa penutup',
          '*italic tanpa penutup',
          '`inline code tanpa tutup',
          '```\nblok kode tidak ditutup\nbaris kedua',
          '[tautan rusak](https://contoh',
          '![gambar rusak](',
          '![uri buruk](http://[::1:bad)',
          '### ',
          '1. ',
          '- ',
          '| Kolom A | Kolom B\n|---',
          '> > > kutipan bertingkat\n***___~~~',
          '',
          '   \n  ',
        ];

        for (var i = 0; i < malformedCases.length; i++) {
          await tester.pumpWidget(
            _wrap(
              BowWowChatBubble(
                message: AiChatMessage(
                  id: 'malformed-$i',
                  sender: AiMessageSender.assistant,
                  text: malformedCases[i],
                  createdAt: now,
                ),
                onOpenMenuDetail: (_) {},
              ),
            ),
          );
          await tester.pump();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Malformed case #$i failed: ${malformedCases[i]}',
          );
        }
      },
    );

    testWidgets(
      'long URL, long inline code, fenced code block, tabel Markdown lebar, dan respons panjang tidak overflow pada viewport sempit (320dp) serta scrolling percakapan tetap berfungsi',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        final longReply = StringBuffer()
          ..writeln('## Perbandingan Lengkap Menu Kantin')
          ..writeln()
          ..writeln(
            'Tautan referensi super panjang: https://kantin-cerdas.kampus.ac.id/katalog/rekomendasi-makan-siang-hemat-tanpa-spasi-01234567890123456789',
          )
          ..writeln()
          ..writeln(
            'Kode token panjang: `super_long_inline_code_identifier_without_spaces_0123456789abcdefghijklmnopqrstuvwxyz`',
          )
          ..writeln()
          ..writeln('```')
          ..writeln(
            'KANTIN_BU_SARI_BLOK_A | NASI_GORENG_AYAM_SPESIAL_RP15000 | ESTIMASI_WAKTU_TUNGGU_10_MENIT',
          )
          ..writeln('```')
          ..writeln()
          ..writeln('| No | Nama Menu | Kantin | Lokasi | Harga | Status |')
          ..writeln('| --- | --- | --- | --- | --- | --- |')
          ..writeln(
            '| 1 | Nasi Goreng Ayam Spesial | Kantin Bu Sari | Kampus Utama Blok A | Rp15.000 | Tersedia |',
          )
          ..writeln(
            '| 2 | Mie Ayam Bakso Jumbo | Kantin Bu Ani | Kampus Utama Blok B | Rp13.000 | Tersedia |',
          )
          ..writeln();
        for (var i = 1; i <= 18; i++) {
          longReply.writeln(
            '$i. **Menu Pilihan #$i** — deskripsi panjang agar daftar percakapan melebihi tinggi layar dan dapat digulir dengan mulus.',
          );
        }

        await tester.pumpWidget(
          MaterialApp(
            theme: KcTheme.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.5)),
              child: child!,
            ),
            home: FoodAssistantPage(
              aiState: AiAssistantState(
                messages: [
                  AiChatMessage(
                    id: 'u-scroll',
                    sender: AiMessageSender.user,
                    text: 'Bandingkan semua menu hemat hari ini',
                    createdAt: now,
                  ),
                  AiChatMessage(
                    id: 'a-long',
                    sender: AiMessageSender.assistant,
                    text: longReply.toString(),
                    createdAt: now,
                    recommendations: [_sampleRecommendation()],
                  ),
                ],
              ),
              onSendMessage: (_) async => true,
              onOpenMenuDetail: (_) {},
              clock: () => now,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Pastikan MarkdownBody tidak membuat Scrollable vertikal di dalam bubble.
        final verticalScrollablesInsideMarkdown = tester
            .widgetList<Scrollable>(
              find.descendant(
                of: find.byType(MarkdownBody),
                matching: find.byType(Scrollable),
              ),
            )
            .where((s) => s.axisDirection == AxisDirection.down || s.axisDirection == AxisDirection.up)
            .toList();
        expect(verticalScrollablesInsideMarkdown, isEmpty);

        // Tabel lebar & code block memiliki horizontal SingleChildScrollView tanpa overflow.
        expect(find.byType(Table), findsOneWidget);
        final horizontalScrollables = tester
            .widgetList<Scrollable>(
              find.descendant(
                of: find.byType(MarkdownBody),
                matching: find.byType(Scrollable),
              ),
            )
            .where(
              (s) =>
                  s.axisDirection == AxisDirection.right ||
                  s.axisDirection == AxisDirection.left,
            )
            .toList();
        expect(horizontalScrollables.length, greaterThanOrEqualTo(2));

        // Scrolling vertikal percakapan utama tetap berfungsi.
        final listViewFinder = find.byType(ListView);
        expect(listViewFinder, findsOneWidget);
        await tester.drag(listViewFinder, const Offset(0, -450));
        await tester.pumpAndSettle();

        final listScrollable = tester.state<ScrollableState>(
          find.descendant(
            of: listViewFinder,
            matching: find.byType(Scrollable),
          ).first,
        );
        expect(listScrollable.position.pixels, greaterThan(0));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'konsisten pada Light mode dan Dark mode dengan warna token tema serta recommendation cards tetap berfungsi',
      (tester) async {
        for (final entry in [
          (name: 'Light', theme: KcTheme.light, colors: KcColors.light),
          (name: 'Dark', theme: KcTheme.dark, colors: KcColors.dark),
        ]) {
          String? openedId;
          await tester.pumpWidget(
            MaterialApp(
              theme: entry.theme,
              home: FoodAssistantPage(
                aiState: AiAssistantState(
                  messages: [
                    AiChatMessage(
                      id: 'a-theme-${entry.name}',
                      sender: AiMessageSender.assistant,
                      text:
                          '## Pilihan ${entry.name}\nCoba **Nasi Goreng** (`Rp15.000`) *sekarang*.',
                      createdAt: now,
                      recommendations: [
                        _sampleRecommendation(id: 'rec-${entry.name}'),
                      ],
                    ),
                  ],
                ),
                onSendMessage: (_) async => true,
                onOpenMenuDetail: (rec) => openedId = rec.id,
                clock: () => now,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final mdFinder = find.byType(MarkdownBody);
          final spans = _collectLeafTextSpans(tester, mdFinder);

          final heading = spans.firstWhere(
            (e) => e.text == 'Pilihan ${entry.name}',
          );
          expect(heading.style?.color, entry.colors.onSurface);

          final code = spans.firstWhere((e) => e.text == 'Rp15.000');
          expect(code.style?.color, entry.colors.onSurface);
          expect(
            code.style?.backgroundColor,
            entry.colors.surfaceContainerHigh,
          );

          await tester.tap(find.widgetWithText(TextButton, 'Lihat Detail'));
          await tester.pumpAndSettle();
          expect(openedId, 'rec-${entry.name}', reason: entry.name);
          expect(tester.takeException(), isNull, reason: entry.name);
        }
      },
    );
  });
}
