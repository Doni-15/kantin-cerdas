import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_grounded_explanation_validator.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_catalog_rpc_budget.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_context_policy.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_context_resolver.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_conversation_context.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_catalog_retrieval.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_intent_parser.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_catalog_prompt_safety.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_catalog_query.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_circuit_breaker.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_input_guard.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_text_normalizer.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_response_builder.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider_config.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_store.dart';

class AiService {
  AiService({
    required AiStore store,
    required AiProvider provider,
    required AiProviderConfig config,
    AiCircuitBreaker? circuitBreaker,
    DateTime Function()? clock,
  }) : this._(
         store: store,
         provider: provider,
         config: config,
         circuitBreaker:
             circuitBreaker ??
             AiCircuitBreaker(
               failureThreshold: config.circuitBreakerThreshold,
               cooldown: config.circuitBreakerCooldown,
               rpmLimit: config.projectRpmLimit,
               clock: clock,
             ),
         clock: clock ?? DateTime.now,
       );

  AiService._({
    required this._store,
    required this._provider,
    required this._config,
    required this._circuitBreaker,
    required this._clock,
  });

  final AiStore _store;
  final AiProvider _provider;
  final AiProviderConfig _config;
  final AiCircuitBreaker _circuitBreaker;
  final DateTime Function() _clock;

  Future<AiQuotaSnapshot> _getQuota(String customerId) => _store.getQuotaStatus(
    customerId,
    dailyLimit: _config.dailyUserLimit,
    projectDailyCap: _config.projectDailyCap,
    now: _clock(),
  );

  Future<AiStatusSnapshot> getStatus(String customerId) async {
    final quota = await _getQuota(customerId);
    final activation = _provider.checkActivation();
    final breakerOpen = _circuitBreaker.isCircuitOpen;
    final ready = activation.isValid && !breakerOpen;
    return AiStatusSnapshot(
      providerEnabled: _config.enabled,
      providerReady: ready,
      model: _config.model,
      fallbackActive: !ready,
      reasonCode: breakerOpen ? 'circuit_open' : activation.reasonCode,
      reasonMessage: breakerOpen
          ? 'Layanan AI sedang dalam masa jeda perlindungan otomatis.'
          : activation.message,
      quota: quota,
    );
  }

  Future<({List<AiMenuRecommendation> items, AiQuotaSnapshot quota})>
  recommendCatalog(
    String customerId, {
    String query = '',
    int? maxBudget,
    bool includeUnavailable = false,
  }) async {
    final analysis = AiInputGuard.analyze(
      query,
      explicitMaxBudget: maxBudget,
      explicitIncludeUnavailable: includeUnavailable,
    );
    final intent = classifyAiIntent(analysis, catalogOnly: true);
    final quota = await _getQuota(customerId);
    final catalogQuery = intent.query;
    if (catalogQuery == null || intent.kind == AiIntentKind.clarify) {
      return (items: <AiMenuRecommendation>[], quota: quota);
    }
    final selection = await retrieveCatalog(_store, catalogQuery);
    return (
      items: boundedCatalogCards(
        selection.items
            .where((item) => matchesCatalogConstraints(item, catalogQuery))
            .toList(),
      ),
      quota: quota,
    );
  }

  Future<AiChatResult> chat(
    String customerId, {
    required String message,
    int? maxBudget,
    bool? includeUnavailable,
    AiConversationContext? conversationContext,
  }) async {
    final budget = AiCatalogRpcBudget();
    if (conversationContext == null) {
      return _chatSingleTurn(
        customerId,
        message: message,
        maxBudget: maxBudget,
        includeUnavailable: includeUnavailable,
        budget: budget,
      );
    }
    final contextVersion = conversationContext.version;
    final raw = AiInputGuard.analyze(
      message,
      explicitMaxBudget: maxBudget,
      explicitIncludeUnavailable: includeUnavailable,
    );
    // Symmetric pre-SQL outbound prompt safety across ALL opt-in paths
    // (including _referenceTurn): blocks prompt injection BEFORE any SQL RPC
    // and clears active conversation context.
    if (!raw.containsSensitiveData &&
        !raw.isTransactionAttempt &&
        !isSafeOutboundPrompt(raw.normalizedMessage)) {
      final quota = await _getQuota(customerId);
      return _localReply(
        raw,
        quota,
        'sensitive_input_blocked',
        'Informasi sensitif atau instruksi yang tidak dapat dipastikan aman tidak dikirim ke layanan AI.',
      ).withConversationContext(
        AiConversationContext(null, version: contextVersion),
      );
    }
    final prior = activeSemanticState(conversationContext, _clock());
    final turn = resolveAiContext(contextualBudgetDelta(raw, prior), prior);
    if (turn.referenceOperation != null) {
      return _referenceTurn(
        customerId,
        turn,
        budget,
        contextVersion: contextVersion,
      );
    }
    final result = await _chatSingleTurn(
      customerId,
      message: message,
      maxBudget: maxBudget,
      includeUnavailable: includeUnavailable,
      budget: budget,
      resolved: turn,
      contextVersion: contextVersion,
    );
    return result.withConversationContext(
      result.conversationContext ??
          nextSemanticContext(turn, result, _clock(), version: contextVersion),
    );
  }

  Future<AiChatResult> _referenceTurn(
    String customerId,
    AiResolvedTurn turn,
    AiCatalogRpcBudget budget, {
    int contextVersion = 1,
  }) async {
    final prior = turn.prior! as AiCatalogContext,
        quota = await _getQuota(customerId);
    final ids = turn.ordinals.map((n) => prior.refs[n - 1]).toList(),
        analysis = turn.analysis,
        operation = turn.referenceOperation!;
    List<AiMenuRecommendation> rows;
    try {
      final fresh = await verifyCatalogReferences(
        _store,
        ids,
        budget: budget,
        maxPrice: operation == AiReferenceOperation.cheaper
            ? null
            : analysis.maxBudget,
        includeUnavailable: analysis.includeUnavailable,
      );
      final byId = {
        for (final item in fresh)
          if (ids.contains(item.id) &&
              (operation == AiReferenceOperation.cheaper ||
                  analysis.maxBudget == null ||
                  item.price <= analysis.maxBudget!) &&
              (analysis.includeUnavailable ||
                  item.isOrderable &&
                      item.isAvailable &&
                      item.stall.isOpen &&
                      item.stall.ownerIsActive))
            item.id: item,
      };
      rows = [
        for (final id in ids)
          if (byId.containsKey(id)) byId[id]!,
      ];
    } catch (_) {
      rows = [];
    }
    final focus = turn.ordinals.length == 1 ? turn.ordinals.single : null;
    if (operation == AiReferenceOperation.safety) {
      return _localReply(
        analysis,
        quota,
        'catalog_food_safety',
        'Keamanan dan kandungan menu yang dimaksud belum dapat dipastikan dari katalog. Konfirmasikan bahan dan risiko kontaminasi silang kepada pemilik kantin.',
      ).withConversationContext(
        boundedContext(
          retainedCatalogContext(prior, _clock(), focus: focus, safety: true),
          version: contextVersion,
        ),
      );
    }
    if (rows.length != ids.length) {
      return _localReply(
        analysis,
        quota,
        'clarification_required',
        'Menu yang kamu maksud tidak dapat diverifikasi atau tidak lagi memenuhi syarat. Sebutkan pilihan lain.',
      ).withConversationContext(
        boundedContext(
          retainedCatalogContext(
            prior,
            _clock(),
            pending: AiContextPending.reference,
          ),
          version: contextVersion,
        ),
      );
    }
    if (operation == AiReferenceOperation.recommendation) {
      final old = prior.filters;
      var cap = analysis.maxBudget ?? old.maxPrice;
      var floor = analysis.minPrice ?? old.minPrice;
      if (floor != null && cap != null && floor > cap) {
        if (analysis.minPrice != null && analysis.maxBudget == null) {
          cap = null;
        } else if (analysis.maxBudget != null && analysis.minPrice == null) {
          floor = null;
        } else {
          floor = analysis.minPrice;
        }
      }
      final query = AiCatalogQuery(
        keyword: old.keyword,
        category: old.category,
        stallName: old.stallName,
        exactName: old.exactName,
        minPrice: floor,
        maxPrice: cap,
        excludeTerms: old.excludeTerms,
        availabilityMode: AiAvailabilityMode.orderableOnly,
        limit: 16,
      );
      final effective = effectiveAnalysis(
        analysis,
        minPrice: query.minPrice,
        budget: cap,
        availabilityMode: AiAvailabilityMode.orderableOnly,
        safety: false,
      );
      final matched = rows
          .where((m) => matchesCatalogConstraints(m, query))
          .take(16)
          .toList();
      final resolved = AiResolvedTurn(
        effective,
        AiIntent(
          AiIntentKind.recommendation,
          query: query,
          preferences: {
            ...prior.preferences,
            ...turn.intent.preferences,
          }.toList(),
          preferenceTraits: mergePreferenceTraits(
            prior.preferenceTraits,
            turn.intent.preferenceTraits,
            removed: turn.intent.removedPreferenceTraits,
            replaceAll: turn.intent.clearPreferences,
          ),
        ),
        prior: prior,
      );
      final result = await _chatSingleTurn(
        customerId,
        message: analysis.normalizedMessage,
        budget: budget,
        resolved: resolved,
        contextVersion: contextVersion,
        preselected: AiCatalogSelection(
          items: matched,
          matchingCount: matched.length,
          totalKnown: false,
        ),
        quotaOverride: quota,
      );
      return result.withConversationContext(
        nextSemanticContext(
          resolved,
          result,
          _clock(),
          version: contextVersion,
        ),
      );
    }
    if (operation == AiReferenceOperation.cheaper) {
      if (rows.isEmpty) {
        return _localReply(
          analysis,
          quota,
          'clarification_required',
          'Sebutkan satu pilihan pembanding dengan harga yang dapat dibandingkan.',
        ).withConversationContext(
          boundedContext(
            retainedCatalogContext(prior, _clock()),
            version: contextVersion,
          ),
        );
      }
      final anchor = rows.reduce((a, b) => a.price <= b.price ? a : b);
      if (anchor.price <= 0) {
        return _localReply(
          analysis,
          quota,
          'clarification_required',
          'Sebutkan satu pilihan pembanding dengan harga yang dapat dibandingkan.',
        ).withConversationContext(
          boundedContext(
            retainedCatalogContext(prior, _clock()),
            version: contextVersion,
          ),
        );
      }
      final threshold = anchor.price - 1;
      final mainBudget = analysis.maxBudget ?? prior.filters.maxPrice;
      final workingCap = mainBudget != null && mainBudget < threshold
          ? mainBudget
          : threshold;
      final activeFloor = analysis.minPrice ?? prior.filters.minPrice;
      // R01: Never silently drop or relax an active minimum price floor when
      // the relative-cheaper intersection [activeFloor, workingCap] is empty.
      if (activeFloor != null && activeFloor > workingCap) {
        final rangeText = mainBudget == null
            ? ' dengan batas minimal ${formatIdr(activeFloor)}'
            : activeFloor <= mainBudget
            ? ' dalam kisaran ${formatIdr(activeFloor)} sampai ${formatIdr(mainBudget)}'
            : ' dengan batas minimal ${formatIdr(activeFloor)} dan batas maksimal ${formatIdr(mainBudget)}';
        final safe = AiInputGuard.enforceFoodSafetyOutput(
          'Belum ada pilihan lain yang lebih murah dari ${anchor.name} (${formatIdr(anchor.price)})$rangeText. '
          'Jika ingin melihat menu di bawah ${formatIdr(activeFloor)}, ubah batas harga minimum terlebih dahulu.',
          requireUncertainty: false,
        );
        return AiChatResult(
          status: AiResponseStatus.catalogFallback,
          reply: safe.text,
          recommendations: const [],
          isGeneralCulinary: false,
          isVerifiedCatalogData: true,
          hasUncertaintyNotice: safe.addedNotice,
          fallbackUsed: true,
          fallbackReason: 'catalog_no_match',
          quota: quota,
          providerEnabled: _config.enabled,
          providerModel: _config.model,
          appliedMaxBudget: mainBudget,
          conversationContext: boundedContext(
            retainedCatalogContext(
              prior,
              _clock(),
              focus: focus ?? prior.focus,
            ),
            version: contextVersion,
          ),
        );
      }
      final query = AiCatalogQuery(
        keyword: prior.filters.exactName == null ? prior.filters.keyword : '',
        category: prior.filters.category,
        stallName: prior.filters.stallName,
        minPrice: activeFloor,
        maxPrice: workingCap,
        excludeTerms: prior.filters.excludeTerms,
        availabilityMode: AiAvailabilityMode.orderableOnly,
        limit: 24,
      );
      final effective = effectiveAnalysis(
        analysis,
        minPrice: activeFloor,
        budget: workingCap,
        availabilityMode: AiAvailabilityMode.orderableOnly,
        safety: false,
      );
      final result = await _deterministicCheaper(
        query,
        effective,
        quota,
        anchor: anchor,
        budget: budget,
      );
      if (result.recommendations.isEmpty) {
        if (result.fallbackReason != 'catalog_no_match') {
          return result.withConversationContext(
            boundedContext(
              retainedCatalogContext(
                prior,
                _clock(),
                focus: focus ?? prior.focus,
                pending: AiContextPending.scope,
              ),
              version: contextVersion,
            ),
          );
        }
        final safe = AiInputGuard.enforceFoodSafetyOutput(
          'Belum ada pilihan lain yang lebih murah dari ${anchor.name} (${formatIdr(anchor.price)}) pada kriteria saat ini.',
          requireUncertainty: false,
        );
        return AiChatResult(
          status: AiResponseStatus.catalogFallback,
          reply: safe.text,
          recommendations: const [],
          isGeneralCulinary: false,
          isVerifiedCatalogData: true,
          hasUncertaintyNotice: safe.addedNotice,
          fallbackUsed: true,
          fallbackReason: 'catalog_no_match',
          quota: quota,
          providerEnabled: _config.enabled,
          providerModel: _config.model,
          appliedMaxBudget: mainBudget,
          conversationContext: boundedContext(
            retainedCatalogContext(
              prior,
              _clock(),
              focus: focus ?? prior.focus,
            ),
            version: contextVersion,
          ),
        );
      }
      // Preserve MAIN conversation budget (mainBudget), active price floor,
      // original broad category, and prior preferences/traits in semantic context.
      return result.withConversationContext(
        nextSemanticContext(
          AiResolvedTurn(
            effective,
            AiIntent(
              AiIntentKind.deterministic,
              query: query,
              preferences: prior.preferences,
              preferenceTraits: prior.preferenceTraits,
            ),
            prior: prior,
          ),
          result,
          _clock(),
          version: contextVersion,
          persistedMaxPrice: mainBudget,
          preserveMainBudget: true,
        ),
      );
    }
    final askStall = RegExp(
      r'\b(kantin|stan|warung|kedai|toko|blok|lokasi|dimana|di mana|mana|penjual|milik)\b',
      caseSensitive: false,
    ).hasMatch(analysis.normalizedMessage);
    final askCategory = RegExp(
      r'\b(kategori|jenis|termasuk)\b',
      caseSensitive: false,
    ).hasMatch(analysis.normalizedMessage);
    final lines = rows.map((item) {
      final safeBlock = safeProviderBlock(item.stall.block);
      final blockSuffix = safeBlock == null
          ? ''
          : RegExp(r'^blok\b', caseSensitive: false).hasMatch(safeBlock)
          ? ' ($safeBlock)'
          : ' (Blok $safeBlock)';
      final parts = <String>[
        '${item.name}: ${formatIdr(item.price)}',
        if (askStall) 'dari ${item.stall.name}$blockSuffix',
        if (askCategory) 'kategori ${item.category}',
        item.isOrderable ? 'tercatat dapat dipesan' : 'tidak dapat dipesan',
      ];
      return '${parts.join('; ')}.';
    }).toList();
    if (operation == AiReferenceOperation.compare && rows.length == 2) {
      final diff = (rows[0].price - rows[1].price).abs();
      lines.add(
        diff == 0
            ? 'Keduanya memiliki harga yang sama.'
            : 'Selisih harganya ${formatIdr(diff)}; ${rows[0].price < rows[1].price ? rows[0].name : rows[1].name} lebih murah.',
      );
    }
    final safe = AiInputGuard.enforceFoodSafetyOutput(
      lines.join(' '),
      requireUncertainty: false,
    );
    return AiChatResult(
      status: AiResponseStatus.catalogFallback,
      reply: safe.text,
      recommendations: const [],
      isGeneralCulinary: false,
      isVerifiedCatalogData: true,
      hasUncertaintyNotice: safe.addedNotice,
      fallbackUsed: true,
      fallbackReason: 'deterministic_catalog',
      quota: quota,
      providerEnabled: _config.enabled,
      providerModel: _config.model,
      appliedMaxBudget: analysis.maxBudget,
      conversationContext: boundedContext(
        retainedCatalogContext(prior, _clock(), focus: focus),
        version: contextVersion,
      ),
    );
  }

  Future<AiChatResult> _chatSingleTurn(
    String customerId, {
    required String message,
    int? maxBudget,
    bool? includeUnavailable,
    required AiCatalogRpcBudget budget,
    AiResolvedTurn? resolved,
    int contextVersion = 1,
    AiCatalogSelection? preselected,
    AiQuotaSnapshot? quotaOverride,
  }) async {
    final analysis =
        resolved?.analysis ??
        AiInputGuard.analyze(
          message,
          explicitMaxBudget: maxBudget,
          explicitIncludeUnavailable: includeUnavailable,
        );

    final quotaBefore = quotaOverride ?? await _getQuota(customerId);

    if (analysis.containsSensitiveData) {
      final privacyText = analysis.isAllergenOrNutritionQuery
          ? 'Demi privasi data medis, riwayat alergi atau kondisi kesehatan pribadi tidak dikirim ke layanan AI eksternal. Untuk memastikan keamanan alergen suatu menu, konfirmasikan langsung kepada pemilik kantin.'
          : 'Demi privasi dan keamanan data, informasi pribadi atau sensitif (seperti email, nomor telepon, atau kode rahasia) tidak dikirim ke layanan AI eksternal. Gunakan kata kunci menu biasa untuk mencari makanan di katalog.';
      final safeReply = AiInputGuard.enforceFoodSafetyOutput(
        privacyText,
        requireUncertainty: analysis.isAllergenOrNutritionQuery,
      );
      return AiChatResult(
        status: AiResponseStatus.catalogFallback,
        reply: safeReply.text,
        recommendations: const [],
        isGeneralCulinary: false,
        isVerifiedCatalogData: true,
        hasUncertaintyNotice: safeReply.addedNotice,
        fallbackUsed: true,
        fallbackReason: 'sensitive_input_blocked',
        quota: quotaBefore,
        providerEnabled: _config.enabled,
        providerModel: _config.model,
        appliedMaxBudget: analysis.maxBudget,
      );
    }

    final intent = resolved?.intent ?? classifyAiIntent(analysis);
    if (intent.kind == AiIntentKind.outOfDomain) {
      return _localReply(
        analysis,
        quotaBefore,
        'out_of_domain',
        'Aku bisa membantu mencari menu kantin dan menjawab pertanyaan seputar makanan atau minuman. Ada makanan yang ingin kamu cari?',
      );
    }
    if (intent.kind == AiIntentKind.transaction) {
      // Transaction requests never reserve quota or invoke the provider.
      final reply = buildAiReadOnlyOrderReply(
        const [],
        maxBudget: null,
        requireUncertainty: analysis.isAllergenOrNutritionQuery,
      );
      return _localReply(
        analysis,
        quotaBefore,
        'read_only_transaction_boundary',
        reply.text,
      );
    }
    // Symmetric outbound prompt safety across BOTH legacy and conversational
    // paths, enforced BEFORE catalog SQL retrieval or provider dispatch.
    if (!isSafeOutboundPrompt(analysis.normalizedMessage)) {
      return _localReply(
        analysis,
        quotaBefore,
        'sensitive_input_blocked',
        'Informasi sensitif atau instruksi yang tidak dapat dipastikan aman tidak dikirim ke layanan AI.',
      );
    }
    if (intent.kind == AiIntentKind.clarify) {
      return _localReply(
        analysis,
        quotaBefore,
        'clarification_required',
        intent.clarification!,
      );
    }
    // C1: Legacy single-turn callers (resolved == null) have no prior context
    // to remove soft traits from; fail closed instead of swallowing negations.
    if (resolved == null && intent.removedPreferenceTraits.isNotEmpty) {
      return _localReply(
        analysis,
        quotaBefore,
        'clarification_required',
        'Katalog belum mencatat detail atribut tersebut secara pasti untuk mengecualikannya. Sebutkan nama menu, kategori, atau pengecualian nama menu (misalnya "selain ...") yang diinginkan.',
      );
    }
    if (intent.kind == AiIntentKind.deterministic) {
      return _deterministic(
        intent.query!,
        analysis,
        quotaBefore,
        requestedCount: intent.requestedCount,
        budget: budget,
      );
    }

    final isCulinary = intent.kind == AiIntentKind.culinary;
    final query = intent.query;
    var activeQuery = query;
    AiCatalogSelection selection;
    var usedTokenTolerance = false;
    try {
      selection =
          preselected ??
          (query == null
              ? const AiCatalogSelection(items: [], matchingCount: 0)
              : await retrieveRecommendationPool(
                  _store,
                  AiCatalogQuery(
                    keyword: query.keyword,
                    category: query.category,
                    stallName: query.stallName,
                    exactName: query.exactName,
                    minPrice: query.minPrice,
                    maxPrice: query.maxPrice,
                    excludeTerms: query.excludeTerms,
                    alternativeKeywords: query.alternativeKeywords,
                    sort: query.sort,
                    limit: 50,
                    availabilityMode: query.availabilityMode,
                    diversityMode: query.diversityMode,
                  ),
                  intent.preferences,
                  budget: budget,
                ));
      if (preselected == null &&
          query != null &&
          !isCulinary &&
          selection.clarification == null &&
          selection.items.isEmpty &&
          query.keyword.isNotEmpty &&
          query.exactName == null &&
          !analysis.isAllergenOrNutritionQuery) {
        final shouldOpenOffload =
            resolved != null &&
            !query.extreme &&
            !intent.hasExplicitEntity &&
            _isOpenConversationalOffload(
              analysis.normalizedMessage,
              query.keyword,
              intent.preferences,
            );
        if (!shouldOpenOffload) {
          final tolerant = await retrieveCatalogTokenFallback(
            _store,
            query,
            budget: budget,
          );
          if (tolerant != null && tolerant.items.isNotEmpty) {
            selection = tolerant;
            usedTokenTolerance = true;
          }
        } else {
          // Single-dispatch semantic offload for unseen conversational
          // situations beyond local resolver vocabulary: keep 100% of hard
          // constraints (minPrice, maxPrice, excludeTerms, category, stallName,
          // availabilityMode) and retrieve a stratified catalog pool for Gemini.
          final broadened = AiCatalogQuery(
            keyword: '',
            category: query.category,
            stallName: query.stallName,
            minPrice: query.minPrice,
            maxPrice: query.maxPrice,
            excludeTerms: query.excludeTerms,
            sort: query.sort,
            limit: 50,
            extreme: false,
            availabilityMode: query.availabilityMode,
            diversityMode: resolveCatalogDiversityMode(
              kind: AiIntentKind.recommendation,
              extreme: false,
              exactName: null,
              keyword: '',
              alternativeKeywords: const [],
              category: query.category,
              availabilityMode: query.availabilityMode,
            ),
          );
          final stratified = await retrieveCatalog(
            _store,
            broadened,
            budget: budget,
          );
          if (stratified.clarification == null && stratified.items.isNotEmpty) {
            selection = stratified;
            activeQuery = broadened;
          }
        }
      }
    } catch (_) {
      return _fallback(
        analysis: analysis,
        catalogMatches: const [],
        quota: quotaBefore,
        status: AiResponseStatus.aiUnavailable,
        fallbackReason: 'catalog_retrieval_unavailable',
      );
    }
    if (selection.clarification != null) {
      return _localReply(
        analysis,
        quotaBefore,
        'clarification_required',
        selection.clarification!,
      );
    }
    var filtered = selection.items
        .where(
          (item) =>
              activeQuery == null ||
              matchesCatalogConstraints(
                item,
                activeQuery,
                allowTokenTolerance: usedTokenTolerance,
              ),
        )
        .toList();
    // Correction C (Boundary 1: eligible population -> 50-row SQL pool):
    // When soft preference traits are active on a broad catalog recommendation
    // and the eligible population exceeds the 50-row primary window with fewer
    // than 3 trait-correlated items in the pool, run at most 2 bounded lexical
    // probes under IDENTICAL hard constraints (staying strictly <= 5 RPCs total).
    if (preselected == null &&
        !isCulinary &&
        activeQuery != null &&
        selection.clarification == null &&
        filtered.isNotEmpty &&
        activeQuery.keyword.isEmpty &&
        activeQuery.alternativeKeywords.isEmpty &&
        activeQuery.exactName == null &&
        intent.preferenceTraits.isNotEmpty &&
        !analysis.isAllergenOrNutritionQuery) {
      final existingTraitMatches = filtered
          .where(
            (m) =>
                scoreCandidateByPreferenceTraits(m, intent.preferenceTraits) >
                0,
          )
          .length;
      final populationExceedsWindow =
          !selection.totalKnown ||
          selection.matchingCount > selection.items.length;
      if (existingTraitMatches < 3 &&
          populationExceedsWindow &&
          budget.attempts <= 2) {
        final probeSeeds = softProbeSeedsForTraits(
          intent.preferenceTraits,
          maxSeeds: 2,
        );
        final seenIds = filtered.map((m) => m.id).toSet();
        final probed = <AiMenuRecommendation>[];
        for (final seed in probeSeeds) {
          if (budget.attempts >= 4) break;
          try {
            final probeRes = await retrieveCatalog(
              _store,
              AiCatalogQuery(
                keyword: seed,
                category: activeQuery.category,
                stallName: activeQuery.stallName,
                minPrice: activeQuery.minPrice,
                maxPrice: activeQuery.maxPrice,
                excludeTerms: activeQuery.excludeTerms,
                sort: activeQuery.sort,
                limit: 12,
                extreme: false,
                availabilityMode: activeQuery.availabilityMode,
                diversityMode: AiDiversityMode.none,
              ),
              budget: budget,
            );
            if (probeRes.clarification != null) continue;
            for (final item in probeRes.items) {
              if (!seenIds.contains(item.id) &&
                  matchesCatalogConstraints(item, activeQuery)) {
                seenIds.add(item.id);
                probed.add(item);
              }
            }
          } catch (_) {
            // Soft probe failure is non-fatal; primary verified pool remains intact.
          }
        }
        if (probed.isNotEmpty) {
          filtered = [...probed, ...filtered];
        }
      }
    }
    // Correction C (Boundary 2: 50-row pool -> 16-item provider window):
    // Softly prioritize trait-correlated verified candidates ahead of .take(16)
    // without ever dropping or relaxing hard constraints.
    final prioritizedFiltered =
        (!isCulinary && intent.preferenceTraits.isNotEmpty)
        ? prioritizeCandidatesByPreferenceTraits(
            filtered,
            intent.preferenceTraits,
          )
        : filtered;
    final catalogMatches = boundedCatalogCards(prioritizedFiltered);
    // The structured SQL count is exact for its own constraints. Exact-name
    // search applies a second DTO predicate; don't present a token-match count
    // as a count of exact-name matches if the candidate window is incomplete.
    final complete =
        selection.totalKnown &&
        selection.matchingCount <= selection.items.length;
    final total = !selection.totalKnown
        ? null
        : query?.exactName == null
        ? selection.matchingCount
        : complete
        ? filtered.length
        : null;
    final sentCandidates = isCulinary
        ? <AiMenuRecommendation>[]
        : safeProviderCandidates(catalogMatches, strict: resolved != null);
    final requestedCount = intent.requestedCount;
    final outputLimit = (requestedCount ?? 5).clamp(1, 16).toInt();
    final fallbackCards = boundedCatalogCards(
      catalogMatches.take((requestedCount ?? 5).clamp(1, 50).toInt()).toList(),
    );
    // Catalog facts cannot establish allergen, ingredient, nutrition or
    // certification safety without verified data. Return an honest local
    // answer before provider activation, RPM acquisition and quota reservation,
    // even when 0 catalog rows match. General culinary education retains its
    // existing provider route.
    if (!isCulinary && analysis.isAllergenOrNutritionQuery) {
      return _fallback(
        analysis: analysis,
        catalogMatches: fallbackCards,
        quota: quotaBefore,
        status: AiResponseStatus.catalogFallback,
        fallbackReason: 'catalog_food_safety',
        matchingCount: total,
        requestedCount: requestedCount,
      );
    }
    if (!isCulinary && catalogMatches.isEmpty) {
      if (total == 0 &&
          query != null &&
          query.keyword.isNotEmpty &&
          query.exactName == null &&
          intent.preferences.isNotEmpty &&
          !analysis.isAllergenOrNutritionQuery) {
        return _localReply(
          analysis,
          quotaBefore,
          'clarification_required',
          'Belum ditemukan pilihan dari kata kunci yang diberikan. Apakah itu nama menu tertentu atau preferensi? Sebutkan nama menu atau anggaran yang diinginkan.',
        );
      }
      return _fallback(
        analysis: analysis,
        catalogMatches: const [],
        quota: quotaBefore,
        status: AiResponseStatus.catalogFallback,
        fallbackReason: total == 0
            ? 'catalog_no_match'
            : 'catalog_retrieval_unavailable',
        matchingCount: total,
        preferences: intent.preferences,
      );
    }
    if (!isCulinary && sentCandidates.isEmpty) {
      return _fallback(
        analysis: analysis,
        catalogMatches: fallbackCards,
        quota: quotaBefore,
        status: AiResponseStatus.aiUnavailable,
        fallbackReason: 'no_safe_provider_candidates',
        matchingCount: total,
        preferences: intent.preferences,
      );
    }
    // A request for more cards than the provider can evaluate is served as a
    // clearly labelled catalog shortlist, not silently truncated AI success.
    if (!isCulinary && requestedCount != null && requestedCount > 16) {
      return _fallback(
        analysis: analysis,
        catalogMatches: fallbackCards,
        quota: quotaBefore,
        status: AiResponseStatus.catalogFallback,
        fallbackReason: 'catalog_large_result',
        matchingCount: total,
        preferences: intent.preferences,
        requestedCount: requestedCount,
      );
    }

    final activation = _provider.checkActivation();
    if (!activation.isValid) {
      return _withOffloadFallbackContext(
        _fallback(
          analysis: analysis,
          catalogMatches: fallbackCards,
          matchingCount: total,
          preferences: intent.preferences,
          requestedCount: requestedCount,
          quota: quotaBefore,
          status: isCulinary
              ? AiResponseStatus.aiUnavailable
              : AiResponseStatus.catalogFallback,
          fallbackReason: activation.reasonCode,
        ),
        resolved: resolved,
        isCulinary: isCulinary,
        originalQuery: query,
        activeQuery: activeQuery,
        intent: intent,
        analysis: analysis,
        contextVersion: contextVersion,
      );
    }

    if (!_circuitBreaker.tryAcquireSlot()) {
      return _withOffloadFallbackContext(
        _fallback(
          analysis: analysis,
          catalogMatches: fallbackCards,
          matchingCount: total,
          preferences: intent.preferences,
          requestedCount: requestedCount,
          quota: quotaBefore,
          status: AiResponseStatus.aiUnavailable,
          fallbackReason: 'circuit_or_rpm_limited',
        ),
        resolved: resolved,
        isCulinary: isCulinary,
        originalQuery: query,
        activeQuery: activeQuery,
        intent: intent,
        analysis: analysis,
        contextVersion: contextVersion,
      );
    }

    final requestKind = isCulinary ? 'general_culinary' : 'catalog_chat';
    final reservation = await _store.reserveCall(
      customerId,
      requestKind: requestKind,
      providerModel: _provider.modelName,
      dailyLimit: _config.dailyUserLimit,
      projectDailyCap: _config.projectDailyCap,
      now: _clock(),
    );

    if (!reservation.reserved || reservation.attemptId == null) {
      return _withOffloadFallbackContext(
        _fallback(
          analysis: analysis,
          catalogMatches: fallbackCards,
          matchingCount: total,
          preferences: intent.preferences,
          requestedCount: requestedCount,
          quota: reservation.quota,
          status: reservation.reason == 'user_quota_exhausted'
              ? AiResponseStatus.quotaExhausted
              : AiResponseStatus.aiUnavailable,
          fallbackReason: reservation.reason,
        ),
        resolved: resolved,
        isCulinary: isCulinary,
        originalQuery: query,
        activeQuery: activeQuery,
        intent: intent,
        analysis: analysis,
        contextVersion: contextVersion,
      );
    }

    final attemptId = reservation.attemptId!;
    final sentIds = sentCandidates.map((item) => item.id).toSet();
    List<AiMenuRecommendation>? sharedFresh;
    var sharedVerificationAttempted = false;
    Future<List<AiMenuRecommendation>> sharedVerification() async {
      if (sharedVerificationAttempted) return sharedFresh ?? const [];
      sharedVerificationAttempted = true;
      final verifyQuery = activeQuery;
      if (sentCandidates.isEmpty || verifyQuery == null) return const [];
      final fresh = await verifyCatalogReferences(
        _store,
        sentIds.toList(),
        budget: budget,
        maxPrice: analysis.maxBudget,
        includeUnavailable: analysis.includeUnavailable,
      );
      sharedFresh = fresh
          .where(
            (item) =>
                sentIds.contains(item.id) &&
                matchesCatalogConstraints(
                  item,
                  verifyQuery,
                  allowTokenTolerance: usedTokenTolerance,
                ),
          )
          .toList();
      return sharedFresh!;
    }

    Future<List<AiMenuRecommendation>> fallbackAfterDispatch() async {
      if (resolved == null) {
        return _revalidateFallback(
          sentCandidates,
          activeQuery,
          outputLimit,
          budget: budget,
          allowTokenTolerance: usedTokenTolerance,
        );
      }
      try {
        final fresh = await sharedVerification();
        final byId = {for (final item in fresh) item.id: item};
        return boundedCatalogCards(
          [
            for (final old in sentCandidates)
              if (byId.containsKey(old.id)) byId[old.id]!,
          ].take(outputLimit).toList(),
        );
      } catch (_) {
        return const [];
      }
    }

    try {
      await _store.finalizeAttempt(
        customerId,
        attemptId: attemptId,
        status: 'dispatched',
      );

      final safeDescriptions = <String, String>{
        for (final item in sentCandidates)
          item.id: ?safeProviderDescription(item.description),
      };
      final safeBlocks = <String, String>{
        for (final item in sentCandidates)
          item.id: ?safeProviderBlock(item.stall.block),
      };
      final aiReply = await _provider.generateReply(
        AiProviderRequest(
          sanitizedPrompt: analysis.normalizedMessage,
          conversationEnabled: resolved != null,
          culinaryTopicHint: resolved?.topicHint,
          minPrice: activeQuery?.minPrice ?? analysis.minPrice,
          maxBudget: analysis.maxBudget,
          strictMaxBudget: analysis.strictMaxBudget,
          activeCategory: activeQuery?.category,
          activeStallName: activeQuery?.stallName,
          excludeTerms: activeQuery?.excludeTerms ?? const [],
          safeDescriptions: safeDescriptions,
          safeBlocks: safeBlocks,
          isGeneralCulinaryQuery: isCulinary,
          maxRecommendations: outputLimit,
          preferences: intent.preferences,
          preferenceTraits: intent.preferenceTraits,
          hasAllergenOrNutritionQuery: analysis.isAllergenOrNutritionQuery,
          includeUnavailable: analysis.includeUnavailable,
          catalogCandidates: sentCandidates,
        ),
      );

      if (resolved != null &&
          (aiReply.recommendedMenuIds.any((id) => !sentIds.contains(id)) ||
              isCulinary != aiReply.isGeneralCulinary)) {
        throw const AiProviderException(
          AiProviderErrorKind.invalidOutput,
          'Respons tidak sesuai lingkup bukti.',
          diagnosticCode: 'response_context_scope',
        );
      }
      final requestedIds = aiReply.recommendedMenuIds
          .where(sentIds.contains)
          .toSet()
          .take(outputLimit)
          .toList();
      final verifiedCards = resolved != null && !isCulinary
          ? await sharedVerification()
          : requestedIds.isEmpty
          ? <AiMenuRecommendation>[]
          : await verifyCatalogReferences(
              _store,
              requestedIds,
              budget: budget,
              maxPrice: analysis.maxBudget,
              includeUnavailable: analysis.includeUnavailable,
            );
      final verifiedById = {for (final item in verifiedCards) item.id: item};
      final finalCards = boundedCatalogCards(
        requestedIds
            .map((id) => verifiedById[id])
            .whereType<AiMenuRecommendation>()
            .where(
              (item) =>
                  activeQuery == null ||
                  matchesCatalogConstraints(
                    item,
                    activeQuery,
                    allowTokenTolerance: usedTokenTolerance,
                  ),
            )
            .toList(),
      );
      if (finalCards.isEmpty && !(isCulinary && aiReply.isGeneralCulinary)) {
        // No model-supplied claims can establish catalog facts.
        throw const AiProviderException(
          AiProviderErrorKind.invalidOutput,
          'Tidak ada rekomendasi provider yang dapat diverifikasi.',
          diagnosticCode: 'no_grounded_ids',
        );
      }
      final String groundedText;
      if (finalCards.isNotEmpty && resolved != null) {
        final plan = aiReply.explanation;
        final allowedSafe = safeProviderCandidates(finalCards, strict: true);
        if (plan == null) {
          throw const AiProviderException(
            AiProviderErrorKind.invalidOutput,
            'Penjelasan tidak dapat diverifikasi.',
            diagnosticCode: 'response_g2_missing_explanation',
          );
        }
        if (allowedSafe.length != finalCards.length) {
          throw const AiProviderException(
            AiProviderErrorKind.invalidOutput,
            'Penjelasan tidak dapat diverifikasi.',
            diagnosticCode: 'response_g2_unsafe_label',
          );
        }
        final verifiedPlan = sanitizeGroundedExplanation(
          plan,
          finalCards,
          minPrice: activeQuery?.minPrice ?? analysis.minPrice,
          maxBudget: analysis.maxBudget,
          preferences: intent.preferences,
          preferenceTraits: intent.preferenceTraits,
          category: activeQuery?.category,
          stallName: activeQuery?.stallName,
          prompt: analysis.normalizedMessage,
        );
        groundedText = renderGroundedExplanation(
          verifiedPlan,
          finalCards,
          minPrice: activeQuery?.minPrice ?? analysis.minPrice,
          maxBudget: analysis.maxBudget,
          strictMaxBudget: analysis.strictMaxBudget,
        );
      } else {
        groundedText = finalCards.isNotEmpty
            ? buildGroundedRecommendationText(
                finalCards,
                aiReply.recommendationReasons,
                maxBudget: analysis.maxBudget,
                requestedCount: requestedCount,
                matchingCount: total,
                preferences: intent.preferences,
              )
            : aiReply.replyText;
      }
      if (finalCards.isEmpty &&
          !(resolved == null
              ? isSafeGeneralProviderText(groundedText)
              : isSafeConversationGeneralText(groundedText))) {
        throw const AiProviderException(
          AiProviderErrorKind.invalidOutput,
          'Respons kuliner mengandung informasi sensitif atau instruksi mencurigakan.',
          diagnosticCode: 'response_general_guard',
        );
      }
      final culinaryDietaryCue =
          isCulinary &&
          aiReply.hasUncertaintyNotice &&
          RegExp(
            r'\b(mengandung|kandungan|bahan|alergi|alergen|kolesterol|natrium|sodium|gula|lemak|diet|pantangan|aman)\b',
            caseSensitive: false,
          ).hasMatch(analysis.normalizedMessage);
      final baseReplyText = resolved != null && isCulinary
          ? 'Pengetahuan kuliner umum (bukan data menu kantin): $groundedText'
          : groundedText;
      final withCulinaryNote =
          culinaryDietaryCue && !analysis.isAllergenOrNutritionQuery
          ? '$baseReplyText\n\nCatatan umum: komposisi bahan, alergen, dan nilai gizi hidangan dapat berbeda tergantung resep dan bahan yang digunakan.'
          : baseReplyText;
      final safeReply = AiInputGuard.enforceFoodSafetyOutput(
        withCulinaryNote,
        requireUncertainty: analysis.isAllergenOrNutritionQuery,
      );
      final effectiveUncertainty = safeReply.addedNotice || culinaryDietaryCue;

      await _store.finalizeAttempt(
        customerId,
        attemptId: attemptId,
        status: 'succeeded',
      );
      _circuitBreaker.recordSuccess();

      final cleanedTopicHint = aiReply.topicHint == null
          ? null
          : normalizeCulinaryTopicHint(aiReply.topicHint!);
      return AiChatResult(
        status: AiResponseStatus.aiResponse,
        reply: safeReply.text,
        recommendations: finalCards,
        isGeneralCulinary: aiReply.isGeneralCulinary && finalCards.isEmpty,
        isVerifiedCatalogData: finalCards.isNotEmpty,
        hasUncertaintyNotice: effectiveUncertainty,
        fallbackUsed: false,
        fallbackReason: null,
        quota: reservation.quota,
        providerEnabled: _config.enabled,
        providerModel: _provider.modelName,
        appliedMaxBudget: analysis.maxBudget,
        conversationContext:
            resolved != null &&
                isCulinary &&
                cleanedTopicHint != null &&
                cleanedTopicHint.isNotEmpty &&
                analysis.normalizedMessage.toLowerCase().contains(
                  cleanedTopicHint.toLowerCase(),
                ) &&
                isSafeCulinaryTopic(cleanedTopicHint)
            ? boundedContext(
                AiCulinaryContext(
                  lastActiveAtMs: _clock().millisecondsSinceEpoch,
                  safetyScope: analysis.isAllergenOrNutritionQuery,
                  pending: AiContextPending.none,
                  topicHint: cleanedTopicHint,
                ),
                version: contextVersion,
              )
            : (resolved != null &&
                  !isCulinary &&
                  activeQuery != null &&
                  !identical(activeQuery, query) &&
                  finalCards.isNotEmpty)
            ? boundedContext(
                AiCatalogContext(
                  lastActiveAtMs: _clock().millisecondsSinceEpoch,
                  safetyScope: analysis.isAllergenOrNutritionQuery,
                  pending: AiContextPending.none,
                  mode: AiContextMode.recommendation,
                  filters: AiContextFilters(
                    keyword: activeQuery.keyword,
                    category: activeQuery.category,
                    stallName: activeQuery.stallName,
                    exactName: activeQuery.exactName,
                    minPrice: activeQuery.minPrice,
                    maxPrice: activeQuery.maxPrice,
                    excludeTerms: activeQuery.excludeTerms,
                    descending: activeQuery.sort == AiCatalogSort.priceDesc,
                    extreme: activeQuery.extreme,
                    availabilityMode: activeQuery.availabilityMode,
                    requestedCount: intent.requestedCount?.clamp(1, 50),
                  ),
                  preferences: intent.preferences,
                  preferenceTraits: intent.preferenceTraits,
                  refs: finalCards.map((m) => m.id.toLowerCase()).toList(),
                  presented: finalCards.length.clamp(0, 5),
                ),
                version: contextVersion,
              )
            : null,
      );
    } on AiProviderException catch (error) {
      final attemptStatus = switch (error.kind) {
        AiProviderErrorKind.timeout ||
        AiProviderErrorKind.networkError => 'uncertain',
        AiProviderErrorKind.invalidOutput => 'invalid_output',
        _ => 'provider_error',
      };
      await _store.finalizeAttempt(
        customerId,
        attemptId: attemptId,
        status: attemptStatus,
      );
      if (error.kind != AiProviderErrorKind.invalidRequest) {
        _circuitBreaker.recordFailure(
          immediateOpen: error.kind == AiProviderErrorKind.rateLimited,
        );
      }

      final fallbackCards = await fallbackAfterDispatch();
      final fb = _fallback(
        analysis: analysis,
        catalogMatches: fallbackCards,
        matchingCount: total,
        preferences: intent.preferences,
        requestedCount: requestedCount,
        quota: await _getQuota(customerId),
        status: AiResponseStatus.aiUnavailable,
        fallbackReason: error.diagnosticCode ?? error.kind.name,
      );
      return _withOffloadFallbackContext(
        fb,
        resolved: resolved,
        isCulinary: isCulinary,
        originalQuery: query,
        activeQuery: activeQuery,
        intent: intent,
        analysis: analysis,
        contextVersion: contextVersion,
      );
    } catch (_) {
      await _store.finalizeAttempt(
        customerId,
        attemptId: attemptId,
        status: 'uncertain',
      );
      _circuitBreaker.recordFailure();
      final fallbackCards = await fallbackAfterDispatch();
      final fb = _fallback(
        analysis: analysis,
        catalogMatches: fallbackCards,
        matchingCount: total,
        preferences: intent.preferences,
        requestedCount: requestedCount,
        quota: await _getQuota(customerId),
        status: AiResponseStatus.aiUnavailable,
        fallbackReason: 'unexpected_provider_failure',
      );
      return _withOffloadFallbackContext(
        fb,
        resolved: resolved,
        isCulinary: isCulinary,
        originalQuery: query,
        activeQuery: activeQuery,
        intent: intent,
        analysis: analysis,
        contextVersion: contextVersion,
      );
    }
  }

  AiChatResult _withOffloadFallbackContext(
    AiChatResult result, {
    required AiResolvedTurn? resolved,
    required bool isCulinary,
    required AiCatalogQuery? originalQuery,
    required AiCatalogQuery? activeQuery,
    required AiIntent intent,
    required AiInputAnalysis analysis,
    required int contextVersion,
  }) {
    if (resolved == null ||
        isCulinary ||
        activeQuery == null ||
        identical(activeQuery, originalQuery) ||
        result.recommendations.isEmpty) {
      return result;
    }
    return result.withConversationContext(
      boundedContext(
        AiCatalogContext(
          lastActiveAtMs: _clock().millisecondsSinceEpoch,
          safetyScope: analysis.isAllergenOrNutritionQuery,
          pending: AiContextPending.none,
          mode: AiContextMode.recommendation,
          filters: AiContextFilters(
            keyword: activeQuery.keyword,
            category: activeQuery.category,
            stallName: activeQuery.stallName,
            exactName: activeQuery.exactName,
            minPrice: activeQuery.minPrice,
            maxPrice: activeQuery.maxPrice,
            excludeTerms: activeQuery.excludeTerms,
            descending: activeQuery.sort == AiCatalogSort.priceDesc,
            extreme: activeQuery.extreme,
            availabilityMode: activeQuery.availabilityMode,
            requestedCount: intent.requestedCount?.clamp(1, 50),
          ),
          preferences: intent.preferences,
          preferenceTraits: intent.preferenceTraits,
          refs: result.recommendations.map((m) => m.id.toLowerCase()).toList(),
          presented: result.recommendations.length.clamp(0, 5),
        ),
        version: contextVersion,
      ),
    );
  }

  AiChatResult _localReply(
    AiInputAnalysis analysis,
    AiQuotaSnapshot quota,
    String reason,
    String reply,
  ) {
    final safeReply = AiInputGuard.enforceFoodSafetyOutput(
      reply,
      requireUncertainty: analysis.isAllergenOrNutritionQuery,
    );
    return AiChatResult(
      status: AiResponseStatus.catalogFallback,
      reply: safeReply.text,
      recommendations: const [],
      isGeneralCulinary: false,
      isVerifiedCatalogData: false,
      hasUncertaintyNotice: safeReply.addedNotice,
      fallbackUsed: true,
      fallbackReason: reason,
      quota: quota,
      providerEnabled: _config.enabled,
      providerModel: _config.model,
      appliedMaxBudget: analysis.maxBudget,
    );
  }

  Future<List<AiMenuRecommendation>> _revalidateFallback(
    List<AiMenuRecommendation> candidates,
    AiCatalogQuery? query,
    int limit, {
    required AiCatalogRpcBudget budget,
    bool allowTokenTolerance = false,
  }) async {
    if (query == null || candidates.isEmpty) return const [];
    try {
      final allowed = candidates.map((item) => item.id).toSet();
      final fresh = await verifyCatalogReferences(
        _store,
        allowed.toList(),
        budget: budget,
        maxPrice: query.maxPrice,
        includeUnavailable: query.includeUnavailable,
      );
      final byId = {for (final item in fresh) item.id: item};
      return boundedCatalogCards(
        candidates
            .map((old) => byId[old.id])
            .whereType<AiMenuRecommendation>()
            .where(
              (item) => matchesCatalogConstraints(
                item,
                query,
                allowTokenTolerance: allowTokenTolerance,
              ),
            )
            .take(limit)
            .toList(),
      );
    } catch (_) {
      return const [];
    }
  }

  /// R05: Executes relative cheaper retrieval under exact hard constraints
  /// while treating the anchor menu's category as a soft relevance signal
  /// whenever the active scope is broader than the anchor's category (e.g.,
  /// `makanan` or `null` when anchor is `Makanan Utama`). Never turns the
  /// anchor category into a hard constraint and never affects deterministic
  /// cheapest/most-expensive (`extreme`) queries.
  Future<AiChatResult> _deterministicCheaper(
    AiCatalogQuery intent,
    AiInputAnalysis analysis,
    AiQuotaSnapshot quota, {
    required AiMenuRecommendation anchor,
    required AiCatalogRpcBudget budget,
  }) async {
    final anchorCat = anchor.category.trim().toLowerCase();
    final useSoftCategory =
        anchorCat.isNotEmpty && intent.category != anchorCat && !intent.extreme;
    if (!useSoftCategory) {
      return _deterministic(intent, analysis, quota, budget: budget);
    }
    try {
      final broadQuery = AiCatalogQuery(
        keyword: intent.keyword,
        category: intent.category,
        stallName: intent.stallName,
        exactName: intent.exactName,
        minPrice: intent.minPrice,
        maxPrice: intent.maxPrice,
        excludeTerms: intent.excludeTerms,
        alternativeKeywords: intent.alternativeKeywords,
        sort: intent.sort,
        limit: 50,
        extreme: false,
        availabilityMode: intent.availabilityMode,
        diversityMode: AiDiversityMode.none,
      );
      final broadSelection = await retrieveCatalog(
        _store,
        broadQuery,
        budget: budget,
      );
      if (broadSelection.clarification != null) {
        return _localReply(
          analysis,
          quota,
          'clarification_required',
          broadSelection.clarification!,
        );
      }
      final broadFiltered = broadSelection.items
          .where((item) => matchesCatalogConstraints(item, intent))
          .toList();
      if (broadFiltered.isEmpty) {
        final safeReply = AiInputGuard.enforceFoodSafetyOutput(
          buildDeterministicCatalogText(intent, broadSelection, const []),
          requireUncertainty: analysis.isAllergenOrNutritionQuery,
        );
        return AiChatResult(
          status: AiResponseStatus.catalogFallback,
          reply: safeReply.text,
          recommendations: const [],
          isGeneralCulinary: false,
          isVerifiedCatalogData: true,
          hasUncertaintyNotice: safeReply.addedNotice,
          fallbackUsed: true,
          fallbackReason: 'catalog_no_match',
          quota: quota,
          providerEnabled: _config.enabled,
          providerModel: _config.model,
          appliedMaxBudget: analysis.maxBudget,
        );
      }

      // Soft same-category retrieval: for recognized categories run 1 bounded
      // SQL probe (still <= 3 RPCs total); for custom Owner categories (OWNER-004)
      // apply pure in-memory stable partition without passing custom p_category.
      var sameCategoryMatches = <AiMenuRecommendation>[];
      if (aiContextCategories.contains(anchorCat) && budget.attempts <= 3) {
        try {
          final sameCatSelection = await retrieveCatalog(
            _store,
            AiCatalogQuery(
              keyword: intent.keyword,
              category: anchorCat,
              stallName: intent.stallName,
              exactName: intent.exactName,
              minPrice: intent.minPrice,
              maxPrice: intent.maxPrice,
              excludeTerms: intent.excludeTerms,
              alternativeKeywords: intent.alternativeKeywords,
              sort: intent.sort,
              limit: intent.limit,
              extreme: false,
              availabilityMode: intent.availabilityMode,
              diversityMode: AiDiversityMode.none,
            ),
            budget: budget,
          );
          if (sameCatSelection.clarification == null) {
            sameCategoryMatches = sameCatSelection.items
                .where((item) => matchesCatalogConstraints(item, intent))
                .toList();
          }
        } catch (_) {
          // L3: Soft same-category SQL probe failure falls back to in-memory
          // stable partitioning of the already-verified broad pool.
          sameCategoryMatches = broadFiltered
              .where((m) => m.category.trim().toLowerCase() == anchorCat)
              .toList();
        }
      } else {
        sameCategoryMatches = broadFiltered
            .where((m) => m.category.trim().toLowerCase() == anchorCat)
            .toList();
      }

      final sameCatIds = sameCategoryMatches.map((m) => m.id).toSet();
      final merged = <AiMenuRecommendation>[
        ...sameCategoryMatches,
        for (final item in broadFiltered)
          if (!sameCatIds.contains(item.id)) item,
      ];
      final cards = boundedCatalogCards(merged.take(intent.limit).toList());
      final baseText = buildDeterministicCatalogText(
        intent,
        broadSelection,
        cards,
      );
      final prioritizedNote = sameCategoryMatches.isNotEmpty
          ? ' Pilihan kategori ${anchor.category} yang lebih murah dari ${anchor.name} (${formatIdr(anchor.price)}) ditampilkan lebih dulu.'
          : '';
      final safeReply = AiInputGuard.enforceFoodSafetyOutput(
        '$baseText$prioritizedNote',
        requireUncertainty: analysis.isAllergenOrNutritionQuery,
      );
      return AiChatResult(
        status: AiResponseStatus.catalogFallback,
        reply: safeReply.text,
        recommendations: cards,
        isGeneralCulinary: false,
        isVerifiedCatalogData: true,
        hasUncertaintyNotice: safeReply.addedNotice,
        fallbackUsed: true,
        fallbackReason: cards.isEmpty
            ? 'catalog_no_match'
            : 'deterministic_catalog',
        quota: quota,
        providerEnabled: _config.enabled,
        providerModel: _config.model,
        appliedMaxBudget: analysis.maxBudget,
      );
    } catch (_) {
      final safeReply = AiInputGuard.enforceFoodSafetyOutput(
        'Pencarian katalog belum tersedia. Tidak ada kuota AI yang dipakai.',
        requireUncertainty: analysis.isAllergenOrNutritionQuery,
      );
      return AiChatResult(
        status: AiResponseStatus.aiUnavailable,
        reply: safeReply.text,
        recommendations: const [],
        isGeneralCulinary: false,
        isVerifiedCatalogData: false,
        hasUncertaintyNotice: safeReply.addedNotice,
        fallbackUsed: true,
        fallbackReason: 'structured_catalog_unavailable',
        quota: quota,
        providerEnabled: _config.enabled,
        providerModel: _config.model,
        appliedMaxBudget: analysis.maxBudget,
      );
    }
  }

  Future<AiChatResult> _deterministic(
    AiCatalogQuery intent,
    AiInputAnalysis analysis,
    AiQuotaSnapshot quota, {
    int? requestedCount,
    required AiCatalogRpcBudget budget,
  }) async {
    try {
      var selection = await retrieveCatalog(
        _store,
        intent.exactName == null
            ? intent
            : AiCatalogQuery(
                keyword: intent.keyword,
                exactName: intent.exactName,
                category: intent.category,
                stallName: intent.stallName,
                minPrice: intent.minPrice,
                maxPrice: intent.maxPrice,
                excludeTerms: intent.excludeTerms,
                alternativeKeywords: intent.alternativeKeywords,
                availabilityMode: intent.availabilityMode,
                diversityMode: AiDiversityMode.none,
                sort: intent.sort,
                extreme: intent.extreme,
                limit: 50,
              ),
        budget: budget,
      );
      var usedTokenTolerance = false;
      if (selection.clarification == null &&
          selection.items.isEmpty &&
          intent.keyword.isNotEmpty &&
          intent.exactName == null &&
          !analysis.isAllergenOrNutritionQuery) {
        final tolerant = await retrieveCatalogTokenFallback(
          _store,
          intent,
          budget: budget,
        );
        if (tolerant != null && tolerant.items.isNotEmpty) {
          selection = tolerant;
          usedTokenTolerance = true;
        }
      }
      if (selection.clarification != null) {
        return _localReply(
          analysis,
          quota,
          'clarification_required',
          selection.clarification!,
        );
      }
      final filtered = selection.items
          .where(
            (item) => matchesCatalogConstraints(
              item,
              intent,
              allowTokenTolerance: usedTokenTolerance,
            ),
          )
          .toList();
      final cards = boundedCatalogCards(filtered.take(intent.limit).toList());
      final exactComplete =
          selection.totalKnown &&
          selection.matchingCount <= selection.items.length;
      final displaySelection = intent.exactName == null
          ? selection
          : AiCatalogSelection(
              items: filtered,
              matchingCount: exactComplete
                  ? filtered.length
                  : selection.matchingCount,
              tieCount: exactComplete && filtered.isNotEmpty
                  ? filtered
                        .where((item) => item.price == filtered.first.price)
                        .length
                  : 0,
              totalKnown: exactComplete,
            );
      final text = buildDeterministicCatalogText(
        intent,
        displaySelection,
        cards,
        requestedCount: requestedCount,
      );
      final safeReply = AiInputGuard.enforceFoodSafetyOutput(
        text,
        requireUncertainty: analysis.isAllergenOrNutritionQuery,
      );
      return AiChatResult(
        status: AiResponseStatus.catalogFallback,
        reply: safeReply.text,
        recommendations: cards,
        isGeneralCulinary: false,
        isVerifiedCatalogData: true,
        hasUncertaintyNotice: safeReply.addedNotice,
        fallbackUsed: true,
        fallbackReason: cards.isEmpty
            ? 'catalog_no_match'
            : 'deterministic_catalog',
        quota: quota,
        providerEnabled: _config.enabled,
        providerModel: _config.model,
        appliedMaxBudget: analysis.maxBudget,
      );
    } catch (_) {
      final safeReply = AiInputGuard.enforceFoodSafetyOutput(
        'Pencarian katalog belum tersedia. Tidak ada kuota AI yang dipakai.',
        requireUncertainty: analysis.isAllergenOrNutritionQuery,
      );
      return AiChatResult(
        status: AiResponseStatus.aiUnavailable,
        reply: safeReply.text,
        recommendations: const [],
        isGeneralCulinary: false,
        isVerifiedCatalogData: false,
        hasUncertaintyNotice: safeReply.addedNotice,
        fallbackUsed: true,
        fallbackReason: 'structured_catalog_unavailable',
        quota: quota,
        providerEnabled: _config.enabled,
        providerModel: _config.model,
        appliedMaxBudget: analysis.maxBudget,
      );
    }
  }

  AiChatResult _fallback({
    required AiInputAnalysis analysis,
    required List<AiMenuRecommendation> catalogMatches,
    required AiQuotaSnapshot quota,
    required AiResponseStatus status,
    required String fallbackReason,
    int? matchingCount,
    List<String> preferences = const [],
    int? requestedCount,
  }) => buildAiFallbackResponse(
    config: _config,
    analysis: analysis,
    catalogMatches: catalogMatches,
    quota: quota,
    status: status,
    fallbackReason: fallbackReason,
    matchingCount: matchingCount,
    preferences: preferences,
    requestedCount: requestedCount,
  );
}

/// Identifies open-ended conversational / situational requests beyond local
/// keyword/preference lists (e.g. "butuh sesuatu yang bikin melek buat
/// begadang", "ide nemenin nongkrong bareng temen") while NEVER misclassifying
/// concrete absent dish searches (e.g. "sushi", "jus durian", "mie ramen buat
/// makan siang", "sushi salmon habis kuliah", or an absent dish paired with a
/// long situational narrative).
bool _isOpenConversationalOffload(
  String rawMessage,
  String residualKeyword,
  List<String> preferences,
) {
  final tokens = residualKeyword
      .trim()
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty)
      .toList();
  if (tokens.isEmpty) return false;
  final strippedRaw = stripSituationalClauses(
    normalizeIndonesianForParsing(rawMessage.toLowerCase()),
  );
  // H1: Concrete dish targets directly after a request/existence verb —
  // including 2-letter culinary roots ("es krim matcha", "mi ramen") and
  // "ada"/"butuh" ("ada ramen jepang", "butuh kopi susu") — MUST NOT offload!
  final directConcreteDish = RegExp(
    r'\b(?:pengen|ingin|mau|cari|carikan|rekomendasi(?:kan)?|sarankan|saran|ada|butuh)\s+(?:banget\s+|sekali\s+)?(?:makan\s+|minum\s+)?(?!yang\b|sesuatu\b|apa\b|ide\b|makanan\b|minuman\b|camilan\b|menu\b|di\b|ke\b|ya\b|yg\b|ga\b|gak\b)[a-z]{2,}(?:\s+(?!pas\b|sambil\b|buat\b|untuk\b|habis\b|setelah\b|maks\b|maksimal\b|max\b|budget\b|uang\b|rp\b|di\b|selain\b|kecuali\b|bukan\b|gak\b|ga\b|nggak\b|tidak\b|nih\b|dong\b|deh\b|ya\b|aja\b|saja\b|kalau\b)[a-z]{2,}){0,2}(?=\s+(?:pas|sambil|buat|untuk|habis|setelah|maks|maksimal|max|budget|uang|rp|di|selain|kecuali|bukan|gak|ga|nggak|tidak|nih|dong|deh|ya|aja|saja|kalau)\b|\s*[?!.,;]|$)',
  );
  final preVerbalConcreteDish = RegExp(
    r'\b(?!yang\b|sesuatu\b|apa\b|ide\b|makanan\b|minuman\b|camilan\b|menu\b|di\b|ke\b|ya\b|yg\b|ga\b|gak\b|ada\b|aku\b|saya\b|gue\b|gw\b|budget\b|uang\b|uangku\b)[a-z]{2,}(?:\s+(?!ada\b|yang\b|di\b|ke\b|gak\b|ga\b|nggak\b|tidak\b)[a-z]{2,}){0,2}\s+(?:ada\s+(?:gak|ga|nggak|tidak|kah|ya)\b|apa\s+yang\b)',
  );
  if (directConcreteDish.hasMatch(strippedRaw) ||
      preVerbalConcreteDish.hasMatch(strippedRaw)) {
    return false;
  }
  final hasOpenIndefiniteCue = RegExp(
    r'\b(?:sesuatu|ada\s+ide|bikin\s+\w+|yang\s+(?:bisa|cocok|nyaman|enak|pas)\s+\w+|nemenin|temani|begadang|nugas|skripsi|nongkrong|kehujanan|kedinginan|ngantuk|santai)\b',
  ).hasMatch(strippedRaw);
  if (hasOpenIndefiniteCue && tokens.length >= 2) return true;
  if (tokens.length >= 4 &&
      RegExp(
        r'\b(?:rekomendasi(?:kan)?|saran(?:kan)?|butuh|pengen|ingin|ada\s+ide|kira-kira|enaknya|mending|cocok|pas)\b',
      ).hasMatch(strippedRaw)) {
    return true;
  }
  return false;
}
