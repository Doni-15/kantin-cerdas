import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_tool_contracts.dart';

/// Canonical allowlisted tool names for Bow Wow's 6 generic composable capabilities.
abstract final class BowWowToolNames {
  static const String queryMenuItems = 'query_menu_items';
  static const String queryStalls = 'query_stalls';
  static const String getMenuItemsByIds = 'get_menu_items_by_ids';
  static const String aggregateCatalog = 'aggregate_catalog';
  static const String calculateBudget = 'calculate_budget';
  static const String getAppInfo = 'get_app_info';

  static const Set<String> allowlist = <String>{
    queryMenuItems,
    queryStalls,
    getMenuItemsByIds,
    aggregateCatalog,
    calculateBudget,
    getAppInfo,
  };
}

/// Concise declarative Gemini `functionDeclarations` for all 6 generic tools (REV-007).
const List<AiToolDeclaration> bowWowToolDeclarations = <AiToolDeclaration>[
  AiToolDeclaration(
    name: BowWowToolNames.queryMenuItems,
    description:
        'Search, filter, globally sort, and paginate public Kantin Cerdas menu items. Returns total_matching, top_tie_count, has_more, is_exhaustive.',
    parameters: {
      'type': 'OBJECT',
      'properties': {
        'search_text': {'type': 'STRING', 'description': 'Keywords matching menu/category/description/canteen.'},
        'search_mode': {'type': 'STRING', 'enum': ['all_tokens', 'any_token']},
        'exclude_terms': {'type': 'ARRAY', 'items': {'type': 'STRING'}, 'description': 'Up to 10 terms to exclude.'},
        'stall_id': {'type': 'STRING'},
        'stall_name': {'type': 'STRING'},
        'exclude_stall_ids': {'type': 'ARRAY', 'items': {'type': 'STRING'}},
        'exclude_stall_names': {'type': 'ARRAY', 'items': {'type': 'STRING'}},
        'category': {'type': 'STRING'},
        'exclude_categories': {'type': 'ARRAY', 'items': {'type': 'STRING'}},
        'campus': {'type': 'STRING'},
        'block': {'type': 'STRING'},
        'min_price': {'type': 'INTEGER', 'description': 'Inclusive min IDR.'},
        'max_price': {'type': 'INTEGER', 'description': 'Inclusive max IDR.'},
        'max_wait_minutes': {'type': 'INTEGER'},
        'availability': {
          'type': 'STRING',
          'enum': ['orderable_only', 'all', 'unavailable_only'],
          'description': 'Default orderable_only. Use all when checking a specific named menu or sold-out/closed status.',
        },
        'sort_by': {
          'type': 'STRING',
          'enum': ['price_asc', 'price_desc', 'name_asc', 'wait_minutes_asc'],
        },
        'limit': {'type': 'INTEGER', 'description': '1..50, default 20.'},
        'offset': {'type': 'INTEGER', 'description': '0..500, default 0.'},
      },
    },
  ),
  AiToolDeclaration(
    name: BowWowToolNames.queryStalls,
    description:
        'Search, filter, sort, and inspect listed canteens (open status, campus, block, wait_minutes, menu counts, optional weekly schedules/categories).',
    parameters: {
      'type': 'OBJECT',
      'properties': {
        'search_text': {'type': 'STRING'},
        'campus': {'type': 'STRING'},
        'block': {'type': 'STRING'},
        'is_open': {'type': 'BOOLEAN'},
        'accepting_orders_only': {'type': 'BOOLEAN', 'description': 'Use true when asking which canteens are open/serving orders (excludes closed or inactive owners).'},
        'include_schedules': {'type': 'BOOLEAN', 'description': 'Weekly WIB hours (1=Senin..7=Minggu).'},
        'include_categories': {'type': 'BOOLEAN'},
        'sort_by': {'type': 'STRING', 'enum': ['name_asc', 'wait_minutes_asc', 'menu_count_desc']},
        'limit': {'type': 'INTEGER'},
        'offset': {'type': 'INTEGER'},
      },
    },
  ),
  AiToolDeclaration(
    name: BowWowToolNames.getMenuItemsByIds,
    description: 'Fetch authoritative live price, availability, and canteen status for 1..25 menu UUIDs.',
    parameters: {
      'type': 'OBJECT',
      'properties': {
        'menu_ids': {'type': 'ARRAY', 'items': {'type': 'STRING'}},
      },
      'required': ['menu_ids'],
    },
  ),
  AiToolDeclaration(
    name: BowWowToolNames.aggregateCatalog,
    description: 'Global counts, min/max/avg price or wait, and optional group breakdowns across matching menus or stalls.',
    parameters: {
      'type': 'OBJECT',
      'properties': {
        'entity': {'type': 'STRING', 'enum': ['menu_items', 'stalls']},
        'group_by': {'type': 'STRING', 'enum': ['none', 'stall', 'category', 'campus', 'block', 'availability']},
        'availability': {'type': 'STRING', 'enum': ['all', 'orderable_only', 'unavailable_only']},
        'stall_id': {'type': 'STRING'},
        'stall_name': {'type': 'STRING'},
        'category': {'type': 'STRING'},
        'campus': {'type': 'STRING'},
        'block': {'type': 'STRING'},
        'min_price': {'type': 'INTEGER'},
        'max_price': {'type': 'INTEGER'},
        'search_text': {'type': 'STRING'},
        'exclude_terms': {'type': 'ARRAY', 'items': {'type': 'STRING'}},
        'is_open': {'type': 'BOOLEAN'},
        'limit': {'type': 'INTEGER'},
      },
      'required': ['entity'],
    },
  ),
  AiToolDeclaration(
    name: BowWowToolNames.calculateBudget,
    description:
        'Deterministic calculator for totals, remaining budget, price comparisons, and meal combinations. Pass menu_id to auto-verify live DB prices.',
    parameters: {
      'type': 'OBJECT',
      'properties': {
        'operation': {'type': 'STRING', 'enum': ['sum_and_budget', 'compare_prices', 'find_combinations']},
        'budget': {'type': 'INTEGER'},
        'items': {
          'type': 'ARRAY',
          'items': {
            'type': 'OBJECT',
            'properties': {
              'menu_id': {'type': 'STRING'},
              'label': {'type': 'STRING'},
              'unit_price': {'type': 'INTEGER'},
              'quantity': {'type': 'INTEGER'},
            },
          },
        },
        'groups': {
          'type': 'ARRAY',
          'description': '2..3 candidate groups for find_combinations.',
          'items': {
            'type': 'OBJECT',
            'properties': {
              'group_name': {'type': 'STRING'},
              'candidates': {
                'type': 'ARRAY',
                'items': {
                  'type': 'OBJECT',
                  'properties': {
                    'menu_id': {'type': 'STRING'},
                    'label': {'type': 'STRING'},
                    'unit_price': {'type': 'INTEGER'},
                  },
                },
              },
            },
          },
        },
        'sort_by': {'type': 'STRING', 'enum': ['total_asc', 'total_desc']},
        'limit': {'type': 'INTEGER'},
      },
      'required': ['operation'],
    },
  ),
  AiToolDeclaration(
    name: BowWowToolNames.getAppInfo,
    description: 'Public Kantin Cerdas app info (overview, ordering_flow, assistant_capabilities) or authoritative current WIB date/time.',
    parameters: {
      'type': 'OBJECT',
      'properties': {
        'topic': {
          'type': 'STRING',
          'enum': ['overview', 'ordering_flow', 'assistant_capabilities', 'current_time'],
        },
      },
      'required': ['topic'],
    },
  ),
];
