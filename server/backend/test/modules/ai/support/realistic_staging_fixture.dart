import 'dart:convert';

import 'package:kantin_cerdas_backend/src/modules/ai/data/ai_http_transport.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';

import 'structured_catalog_fixture.dart';

/// Realistic 400-menu multi-category staging distribution fixture
/// (10 stalls x 4 standard categories x 10 items).
/// 100% synthetic data; contains zero real user/owner PII or credentials.
List<FixtureRow> realisticStagingCatalog() {
  final stalls = [
    (name: 'Dapur Nusantara', block: 'A', open: true),
    (name: 'Warung Berkah', block: 'A', open: true),
    (name: 'Kedai Rasa', block: 'B', open: true),
    (name: 'Pojok Mahasiswa', block: 'B', open: true),
    (name: 'Kantin Sejahtera', block: 'C', open: true),
    (name: 'Dapur Rempah', block: 'C', open: true),
    (name: 'Warung Sore', block: 'D', open: true),
    (name: 'Kios Segar', block: 'D', open: true),
    (name: 'Kantin Kampus Barat', block: 'E', open: true),
    (name: 'Warung Tutup', block: 'E', open: false),
  ];

  final mains = [
    ('Nasi Ayam Geprek', 12000, 'Nasi hangat dengan ayam geprek sambal bawang'),
    ('Nasi Rendang', 14000, 'Nasi putih dengan rendang daging sapi'),
    ('Soto Ayam', 12000, 'Soto ayam kuah bening gurih dengan nasi'),
    ('Nasi Goreng Spesial', 13000, 'Nasi goreng telur dan suwiran ayam'),
    ('Mie Goreng Jawa', 12000, 'Mie goreng kecap manis dan sayuran'),
    ('Mie Ayam Bakso', 15000, 'Mie ayam gurih dengan bakso sapi'),
    ('Ayam Bakar Madu', 15000, 'Ayam bakar manis gurih dengan sambal'),
    ('Bakso Urat Komplit', 16000, 'Bakso urat sapi dengan kuah kaldu hangat'),
    ('Nasi Pecel Telur', 11000, 'Nasi sayur bumbu pecel dan telur dadar'),
    ('Pempek Kapal Selam', 14000, 'Pempek ikan tenggiri dengan kuah cuko'),
  ];
  final snacks = [
    ('Siomay', 4000, 'Siomay kukus gurih'),
    ('Bakwan Jagung', 4000, 'Gorengan bakwan jagung renyah'),
    ('Ubi Goreng', 4000, 'Ubi goreng manis hangat'),
    ('Tahu Isi', 5000, 'Tahu isi sayur renyah'),
    ('Lumpia Ayam', 6000, 'Lumpia goreng isi ayam dan sayur'),
    ('Pisang Goreng', 5000, 'Pisang goreng keju hangat'),
    ('Roti Bakar Cokelat', 8000, 'Roti bakar isi cokelat lumer'),
    ('Risoles Mayo', 6000, 'Risoles isi telur dan mayones'),
    ('Cireng Rujak', 7000, 'Cireng renyah dengan sambal rujak'),
    ('Kentang Goreng', 10000, 'Kentang goreng gurih porsi camilan'),
  ];
  final desserts = [
    ('Kue Lapis', 5000, 'Kue lapis tradisional lembut'),
    ('Puding Cokelat', 6000, 'Puding cokelat dingin dengan vla'),
    ('Bubur Kacang Hijau', 7000, 'Bubur kacang hijau kuah santan hangat'),
    ('Es Buah Segar', 9000, 'Es buah potong segar dengan sirup'),
    ('Kolak Pisang', 8000, 'Kolak pisang manis kuah santan'),
    ('Klepon Pandan', 5000, 'Klepon isi gula merah tabur kelapa'),
    ('Dadar Gulung', 5000, 'Kue dadar gulung isi unti kelapa'),
    ('Brownies Kukus', 9000, 'Potongan brownies cokelat lembut'),
    ('Salad Buah', 11000, 'Salad buah segar saus yoghurt'),
    ('Es Campur', 10000, 'Es campur aneka isian segar'),
  ];
  final drinks = [
    ('Air Mineral', 3000, 'Air mineral botol dingin'),
    ('Kopi Hitam', 3000, 'Kopi hitam panas diseduh segar'),
    ('Es Teh Manis', 4000, 'Teh manis dingin menyegarkan'),
    ('Es Jeruk Peras', 6000, 'Jeruk peras segar dengan es batu'),
    ('Jus Alpukat', 9000, 'Jus alpukat kental dengan susu cokelat'),
    ('Jus Mangga', 8000, 'Jus mangga manis dingin'),
    ('Es Cokelat', 7000, 'Minuman cokelat dingin'),
    ('Teh Tarik Dingin', 8000, 'Teh tarik susu dingin'),
    ('Matcha Latte', 12000, 'Minuman matcha susu dingin'),
    ('Thai Tea', 9000, 'Teh Thailand manis dengan susu'),
  ];

  final rows = <FixtureRow>[];
  var id = 1;
  for (var s = 0; s < stalls.length; s++) {
    final stall = stalls[s];
    final stallId =
        '20000000-0000-0000-0000-${(s + 1).toString().padLeft(12, '0')}';

    void addGroup(String category, List<(String, int, String)> items) {
      for (var i = 0; i < items.length; i++) {
        final (name, price, desc) = items[i];
        // Make 1 item unavailable in Dapur Nusantara to test availability status.
        final available = !(s == 0 && category == 'Makanan Utama' && i == 9);
        final orderable = stall.open && available;
        rows.add(
          FixtureRow(
            AiMenuRecommendation(
              id: menuId(id++),
              name: name,
              description: desc,
              category: category,
              price: price,
              hasPhoto: false,
              isAvailable: available,
              isOrderable: orderable,
              unavailableReason: !stall.open
                  ? 'stall_closed'
                  : !available
                  ? 'menu_unavailable'
                  : null,
              stall: AiStallSummary(
                id: stallId,
                name: stall.name,
                block: stall.block,
                waitMinutes: 5 + (s % 4) * 3,
                isOpen: stall.open,
                ownerIsActive: true,
              ),
            ),
          ),
        );
      }
    }

    addGroup('Makanan Utama', mains);
    addGroup('Camilan', snacks);
    addGroup('Makanan Penutup', desserts);
    addGroup('Minuman', drinks);
  }
  return rows;
}

/// Creates an AiHarness backed by the realistic 400-menu staging catalog and a
/// deterministic valid G2 responder (for local pipeline mechanics testing only;
/// never a substitute for actual Gemini live inference).
AiHarness realisticStagingHarness({bool enabled = true}) {
  final h = AiHarness(
    enabled: enabled,
    respond: (_, _, body) {
      final ctx = userContext(body);
      final isGeneral = ctx['is_general_culinary_query'] == true;
      if (isGeneral) {
        final hint = ctx['culinary_topic_hint'] as String?;
        final query = (ctx['query'] as String? ?? '').toLowerCase();
        return AiHttpResponse(
          statusCode: 200,
          body: jsonEncode({
            'candidates': [
              {
                'finishReason': 'STOP',
                'content': {
                  'parts': [
                    {
                      'text': jsonEncode({
                        'summary_text': hint != null
                            ? 'Penjelasan spesifik tentang $hint untuk pertanyaan: $query.'
                            : 'Penjelasan kuliner umum untuk $query.',
                        'recommended_menu_ids': <String>[],
                        'is_general_culinary': true,
                        'has_uncertainty_notice': false,
                        'recommendation_reasons': <Object>[],
                      }),
                    },
                  ],
                },
              },
            ],
          }),
        );
      }
      final candidates = (ctx['catalog_candidates'] as List).cast<Map>();
      final selected = candidates.take(2).toList();
      final ids = selected.map((c) => c['id'] as String).toList();
      final maxBudget = ctx['max_budget_idr'] as int?;
      final explanation = <String, Object?>{
        'selection_rationale': maxBudget != null
            ? 'budget_match'
            : 'direct_match',
        'comparison_focus': ids.length >= 2 ? 'price' : 'none',
        'qualifiers': const <String>[],
        'follow_up_slot': 'none',
      };
      return AiHttpResponse(
        statusCode: 200,
        body: jsonEncode({
          'candidates': [
            {
              'finishReason': 'STOP',
              'content': {
                'parts': [
                  {
                    'text': jsonEncode({
                      'summary_text':
                          'Rekomendasi dari kandidat terverifikasi.',
                      'recommended_menu_ids': ids,
                      'is_general_culinary': false,
                      'has_uncertainty_notice': false,
                      'recommendation_reasons': [
                        for (final id in ids)
                          {
                            'menu_id': id,
                            'codes': [
                              if (maxBudget != null) 'within_budget',
                              'available_now',
                            ],
                          },
                      ],
                      'explanation': explanation,
                    }),
                  },
                ],
              },
            },
          ],
        }),
      );
    },
  );
  h.store.rows
    ..clear()
    ..addAll(realisticStagingCatalog());
  return h;
}
