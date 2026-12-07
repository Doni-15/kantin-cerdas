/// Declarative OpenAPI-compatible tool declaration for Gemini native function calling.
class AiToolDeclaration {
  const AiToolDeclaration({
    required this.name,
    required this.description,
    required this.parameters,
  });

  final String name;
  final String description;
  final Map<String, Object?> parameters;

  Map<String, Object?> toGeminiJson() => {
    'name': name,
    'description': description,
    'parameters': parameters,
  };
}

/// Incoming function call emitted by the LLM.
class AiToolCall {
  const AiToolCall({
    required this.name,
    required this.args,
  });

  final String name;
  final Map<String, Object?> args;
}

/// Structured result returned back to the LLM via `functionResponse`.
class AiToolExecutionResult {
  const AiToolExecutionResult({
    required this.name,
    required this.response,
    required this.isError,
    required this.durationMs,
    this.errorCode,
  });

  final String name;
  final Map<String, Object?> response;
  final bool isError;
  final int durationMs;
  final String? errorCode;
}

/// Typed structured query parameters for `query_menu_items` (`kc_ai_tool_query_menu_items`).
class AiMenuQueryInput {
  const AiMenuQueryInput({
    this.searchText,
    this.searchMode = 'all_tokens',
    this.excludeTerms = const [],
    this.stallId,
    this.stallName,
    this.excludeStallIds = const [],
    this.excludeStallNames = const [],
    this.category,
    this.excludeCategories = const [],
    this.campus,
    this.block,
    this.minPrice,
    this.maxPrice,
    this.maxWaitMinutes,
    this.availability = 'orderable_only',
    this.sortBy = 'price_asc',
    this.limit = 20,
    this.offset = 0,
  });

  final String? searchText;
  final String searchMode;
  final List<String> excludeTerms;
  final String? stallId;
  final String? stallName;
  final List<String> excludeStallIds;
  final List<String> excludeStallNames;
  final String? category;
  final List<String> excludeCategories;
  final String? campus;
  final String? block;
  final int? minPrice;
  final int? maxPrice;
  final int? maxWaitMinutes;
  final String availability;
  final String sortBy;
  final int limit;
  final int offset;
}

/// Typed structured query parameters for `query_stalls` (`kc_ai_tool_query_stalls`).
class AiStallQueryInput {
  const AiStallQueryInput({
    this.searchText,
    this.campus,
    this.block,
    this.isOpen,
    this.acceptingOrdersOnly,
    this.includeSchedules = false,
    this.includeCategories = false,
    this.sortBy = 'name_asc',
    this.limit = 20,
    this.offset = 0,
  });

  final String? searchText;
  final String? campus;
  final String? block;
  final bool? isOpen;
  final bool? acceptingOrdersOnly;
  final bool includeSchedules;
  final bool includeCategories;
  final String sortBy;
  final int limit;
  final int offset;
}

/// Typed structured query parameters for `aggregate_catalog` (`kc_ai_tool_aggregate_catalog`).
class AiAggregateCatalogInput {
  const AiAggregateCatalogInput({
    required this.entity,
    this.groupBy = 'none',
    this.availability = 'all',
    this.stallId,
    this.stallName,
    this.category,
    this.campus,
    this.block,
    this.minPrice,
    this.maxPrice,
    this.searchText,
    this.excludeTerms = const [],
    this.isOpen,
    this.limit = 30,
  });

  final String entity;
  final String groupBy;
  final String availability;
  final String? stallId;
  final String? stallName;
  final String? category;
  final String? campus;
  final String? block;
  final int? minPrice;
  final int? maxPrice;
  final String? searchText;
  final List<String> excludeTerms;
  final bool? isOpen;
  final int limit;
}
