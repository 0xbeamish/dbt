# Unified EVM Architecture Evaluation

## Decision

**The unified EVM table approach earns its place for chain-agnostic downstream processing (decoded events, token transfers, stablecoin metrics, DEX volumes, bridge events, native transfers). Chain-specific fee economics stays as per-chain logic that reads FROM the unified tables, not as a parallel pipeline.**

**Date:** 2026-02-19

---

## Background

### The legacy problem

In legacy, chains were processed end-to-end in silos. Each chain had its own decoded events model, token transfers model, stablecoin model, fee model, and metrics model. This led to:

- **Model proliferation**: 50+ staging models per chain, many duplicating identical logic
- **Schema drift**: Bug fixes applied to one chain but not another
- **Parallel/conflicting work**: Multiple people processing the same chain independently
- **Maintenance burden**: A change to token transfer logic required updating every chain's copy

### The nextgen hypothesis

If Gold models produce a standardized schema across all chains, they can be UNION ALL'd into unified EVM tables. Everything downstream of Gold becomes chain-agnostic: one decoded events model, one token transfers model, one stablecoin metrics model — powered by dimension tables (protocol_contracts_seed, chains_seed). Adding a chain reduces to RAW→Gold + seed entries. Everything downstream is "free."

### The question

Does this combination earn its place? We're acknowledging that some downstream processing (fee economics) is inherently chain-specific and will require conditionals. At trillion-row scale, is the unified approach sustainable? Or should chain-specific logic live closer to the chain in per-chain CORE tables?

---

## Evaluation

### What downstream processing is genuinely chain-agnostic?

The EVM standard defines event/trace/transaction semantics uniformly across chains. This means most downstream processing has zero chain-specific logic:

| Downstream Model | Chain-Specific Logic? | Why |
|-----------------|----------------------|-----|
| Decoded events | None | `topic_0 = 0xddf252ad...` is Transfer on every EVM chain. Same ABI, same decode logic. |
| Token transfers | None | Filter decoded events for Transfer. Join to protocol_contracts_seed for token metadata. Seed-driven. |
| Stablecoin metrics | None | Aggregate token transfers where `asset_class = 'stablecoin'`. Seed-driven. |
| Native transfers | Minimal | From traces. Filter for value > 0, standard call types. Minor chain variation possible. |
| DEX swap volumes | None | Decoded swap events at DEX contract addresses from seed. |
| Bridge events | None | Decoded events at bridge contract addresses from seed. |
| NFT transfers | None | Decoded Transfer events for ERC-721/1155 contracts from seed. |
| **Fee calculation** | **Yes — per chain type** | `tx_fee` semantics vary. L1 cost decomposition requires different formulas. Timeboost is Arbitrum-only. |
| **Protocol-specific analytics** | **Yes — per chain** | Arbitrum timeboost, Celo epoch rewards, chain-specific revenue vaults. |
| **Cross-chain observation** | **Yes — multi-chain** | Arbitrum L1 data cost requires querying Ethereum Gold transactions. |

**80-90% of downstream processing is chain-agnostic.** The chain-specific work (fee economics, protocol analytics) is a bounded subset concentrated in a small number of models.

### The "adding a chain is free" test

For each downstream model, ask: **"If I add chain #23, does this model need a code change?"**

| Model | Code change needed? | What's needed instead |
|-------|--------------------|-----------------------|
| Decoded events | No | Nothing — automatic |
| Token transfers | No | Add token contracts to protocol_contracts_seed |
| Stablecoin metrics | No | Stablecoin addresses already in seed from token transfers |
| Native transfers | No | Nothing — automatic |
| DEX volumes | No | Add DEX contracts to seed |
| Fee calculation | Config line | Add chain's `consensus_mechanism` to chain seed; macro handles it |
| Chain-specific analytics | Maybe | Only if chain #23 has unique mechanics (timeboost, epoch rewards, etc.) |

In the unified world, adding a chain = **12 models (RAW/Bronze/Gold) + seed entries + 1 config line**. In the per-chain world, adding a chain = **~20 models** including duplicated decode/transfer/stablecoin logic.

At 50 chains: ~600 models (unified) vs ~1000 models (per-chain). The gap widens with every downstream model added.

### The conditional logic concern

The worry: if fee calculation needs chain-type conditionals, doesn't that undermine the "one model" benefit?

**The conditionals are narrow and concentrated.** They affect one macro (fee calculation), not the entire pipeline:

- Decoded events: **zero conditionals**
- Token transfers: **zero conditionals**
- Stablecoin metrics: **zero conditionals**
- Native transfers: **zero conditionals**
- Fee calculation: **one config-driven macro with ~4 branches** (L1, OP Stack, Arbitrum Nitro, ZK rollup)

One macro with 4 branches is manageable complexity. 28 per-chain token transfer models is not. The conditionals don't cascade — they're isolated to fee economics.

### The trillion-row scale concern

Unified EVM tables may reach trillions of records across 50+ chains. Performance considerations:

**Clustering mitigates most concerns.** Tables are clustered by `(artemis_chain_id, block_date)`. A query filtering one chain + date range prunes 95%+ of micro-partitions. The unified table behaves like a per-chain table for single-chain queries. Cross-chain queries (`GROUP BY chain`) benefit from co-location.

**Total data volume is the same either way.** Whether it's 1 table or 28 tables, the bytes are identical. The question is whether one large MERGE is better or worse than 28 smaller MERGEs. With incremental predicates scoping the MERGE to a narrow lookback window + hash-based change detection, the effective MERGE size is small regardless of total table size.

**Where scale matters:** The MERGE operation for incremental updates is the bottleneck, not reads. Incremental predicates + hash-based filtering already scope the MERGE to recent data. This is a warehouse sizing question (use a larger warehouse for the unified MERGE), not an architecture question.

**The per-chain alternative doesn't solve scale.** 28 separate tables with 28 separate MERGE operations consume similar total compute. And you lose the ability to do efficient cross-chain aggregation.

---

## The Alternative: Per-Chain CORE Tables

In this world, each chain has its own downstream pipeline:

```
Gold (per-chain)
  └→ CORE.ARBITRUM.decoded_events
  └→ CORE.ARBITRUM.token_transfers
  └→ CORE.ARBITRUM.stablecoin_metrics
  └→ CORE.ARBITRUM.fee_metrics
  └→ CORE.ETHEREUM.decoded_events
  └→ CORE.ETHEREUM.token_transfers
  └→ ... (× 28 chains × N models)
```

### Advantages

- Chain-specific logic lives close to the chain — no conditionals
- Each chain's pipeline is self-contained and independently testable
- Failures in one chain don't block others
- Schema can vary per chain if needed

### Disadvantages

- **Model proliferation**: 28 × N models for N downstream types. At N=10, that's 280 models vs ~10 unified.
- **Schema drift**: Someone fixes Arbitrum's token transfer logic but not Polygon's. Over time, per-chain models diverge. This is exactly the legacy problem.
- **Bug propagation**: A bug in stablecoin transfer logic requires updating 28 models. Easy to miss one.
- **Adding a chain is expensive**: Not just RAW→Gold (the easy part), but also decoded events, token transfers, stablecoins, native transfers, DEX volumes, etc. Each needs chain-specific testing.
- **Cross-chain queries require UNION ALL at consumption time**: Consumers wanting "total stablecoin volume across all chains" must know which chains exist and UNION ALL their tables. The unified approach handles this once, at build time.
- **Macro drift**: Even with shared macros, per-chain models tend to accumulate chain-specific overrides and workarounds. The macro becomes a leaky abstraction.

### Assessment

The per-chain approach trades a small amount of conditional complexity in the unified pipeline for a large amount of maintenance burden. The conditionals are concentrated in fee economics (1 macro). The maintenance burden is spread across every downstream model (N models × 28 chains).

---

## Recommended Architecture

```
LAYER 1: Per-Chain Processing (RAW → Gold)
══════════════════════════════════════════
  RAW (per-chain)          ← 1:1 source extraction
    → Bronze (per-chain)   ← normalization, hashing, address lowering, chain metadata
      → Silver (per-chain) ← enrichment where needed (receipts join, genesis union)
        → Gold (per-chain) ← standardized schema, additional_chain_metadata VARIANT

LAYER 2: Unified EVM Tables
══════════════════════════════════════════
  GOLD.EVM.FACT_EVENTS         ← UNION ALL of all Gold events
  GOLD.EVM.FACT_TRANSACTIONS   ← UNION ALL of all Gold transactions
  GOLD.EVM.FACT_BLOCKS         ← UNION ALL of all Gold blocks
  GOLD.EVM.FACT_TRACES         ← UNION ALL of all Gold traces

LAYER 3: Unified Chain-Agnostic Processing
══════════════════════════════════════════
  Decoded events (unified)                          ← UNIFY
    ├→ Token transfers (unified, seed-driven)       ← UNIFY
    │    └→ Stablecoin metrics (unified)            ← UNIFY
    ├→ DEX swap events (unified, seed-driven)       ← UNIFY
    ├→ Bridge events (unified, seed-driven)         ← UNIFY
    └→ NFT transfers (unified, seed-driven)         ← UNIFY
  Native transfers from traces (unified)            ← UNIFY

LAYER 4: Chain-Specific Analytics
══════════════════════════════════════════
  Fee calculation macro (config-driven, reads from unified)
    ├→ get_total_fee_expr(consensus_mechanism)      ← 4 branches
    └→ get_l1_fee_estimate_expr(consensus_mechanism)

  Chain-specific specialty models (reads from unified + per-chain Gold):
    ├→ fact_arbitrum_timeboost_fees                 ← decoded events from unified
    ├→ fact_arbitrum_l1_data_cost                   ← cross-chain: Ethereum Gold
    ├→ fact_celo_epoch_rewards                      ← chain-specific event type
    └→ ... (only where genuinely unique mechanics exist)

LAYER 5: Per-Chain Metrics Assembly
══════════════════════════════════════════
  ez_[chain]_metrics                                ← combines Layers 3 + 4
    ├→ Stablecoin metrics (from unified)
    ├→ Fee economics (from Layer 4 macros)
    ├→ Chain-specific analytics (from Layer 4 models)
    ├→ Price data (CoinGecko, Flipside)
    └→ Market/supply/governance data
```

### Key design principles

**1. Unify where logic is chain-agnostic.** If `topic_0` determines the decode path identically for all chains, one model handles all chains. The chain dimension is absorbed by the UNION ALL.

**2. Per-chain where logic is chain-specific.** Fee economics, protocol-specific revenue, cross-chain observations. These are thin models — they apply specific logic to data already standardized by the unified pipeline, not full parallel pipelines.

**3. Dimension tables drive chain-specific behavior.** Protocol contracts seed determines which tokens are stablecoins. Chain seed's `consensus_mechanism` determines the fee formula. Adding a chain = adding seed rows + Gold models, not code changes to downstream models.

**4. `additional_chain_metadata` VARIANT carries chain-specific data through the unified layer.** Gold doesn't promote chain-specific fields to top-level columns. The VARIANT preserves everything (l1_fee, timeboosted, fee_payer, l1_gas_used, etc.) for analytics-layer macros to unpack per chain type. (See: [l1_fee Gold Schema Analysis](l1_fee_gold_schema_analysis.md))

**5. Config-driven macros handle the bounded conditional logic.** Fee calculation is the primary area where chain-type branching is needed. A macro using `consensus_mechanism` from the chain seed generates the correct SQL per chain type. ~4 branches, not 28 models.

---

## Fee Economics: The Bounded Exception

Fee calculation is the one area where chain-specific logic is unavoidable. Here's why it's manageable:

### The problem

`tx_fee` has different semantics per chain type:

| Chain Type | `tx_fee` means | Total fee |
|-----------|----------------|-----------|
| L1 (Ethereum, Kaia, ...) | Total fee | `tx_fee` |
| OP Stack (Optimism, Ink, ...) | L2 execution only | `tx_fee + l1_fee` (from VARIANT) |
| Arbitrum Nitro | Total (L1 embedded) | `tx_fee` |
| ZK Rollup (Linea) | Total (L1 embedded) | `tx_fee` |

### The solution: config-driven macros (not per-chain models)

```sql
{% macro get_total_fee_expr(consensus_mechanism) %}
  {% if consensus_mechanism == 'op-stack' %}
    tx_fee + COALESCE(additional_chain_metadata:l1_settlement_data:l1_fee::float, 0)
  {% else %}
    tx_fee
  {% endif %}
{% endmacro %}
```

The macro reads `consensus_mechanism` from the chain seed. Adding a new OP Stack chain = adding a seed row with `consensus_mechanism = 'op-stack'`. No macro change needed. Adding a new fee model type (hypothetical future rollup architecture) = adding one branch to the macro.

### Fee decomposition tiers

| Tier | What | Where | Example |
|------|------|-------|---------|
| 1 | Total fee per tx | Config macro on unified data | `get_total_fee_expr()` |
| 2 | L1/L2 decomposition | Config macro on unified data | `get_l1_fee_estimate_expr()` |
| 3 | Cross-chain observation | Per-chain analytics model | `fact_arbitrum_l1_data_cost` (queries Ethereum) |
| 4 | Protocol-specific revenue | Per-chain analytics model | `fact_arbitrum_timeboost_fees`, revenue vaults |

Tiers 1-2 are handled by macros at the analytics layer — no per-chain models needed. Tiers 3-4 are inherently per-chain but are thin models that read from the unified/Gold tables.

---

## Cross-Chain Dependencies

Some analytics require data from multiple chains. These are always analytics-layer models, never unified table concerns:

| Model | Source Chains | Purpose |
|-------|-------------|---------|
| `fact_arbitrum_l1_data_cost` | Ethereum Gold txns → Arbitrum batch poster addresses | Actual ETH spent on L1 for Arbitrum batch posting |
| Bridge flow analysis | Source chain events + destination chain events | End-to-end bridge tracking |
| L1 settlement cost (future, all L2s) | Ethereum Gold txns → per-L2 sequencer/poster contracts | Generalized L1 cost attribution |

The unified table provides the building blocks. Cross-chain models JOIN across per-chain Gold tables or unified tables. This pattern works regardless of whether the pipeline is unified or per-chain.

---

## What Changes Are Needed

### Immediate (this PR / next PR)

1. **Gold transactions: Add `additional_chain_metadata` passthrough.** Currently dropped after l1_fee extraction. Must be carried through to match Gold blocks and enable analytics-layer VARIANT unpacking. (See: [l1_fee analysis](l1_fee_gold_schema_analysis.md))

2. **Gold transactions: Drop `l1_fee` as promoted column.** Replace with VARIANT passthrough. Fee calculation moves to analytics macros.

3. **Align per-chain Gold schema with unified model expectations.** Current mismatch: Gold models output 24 columns; unified model expects ~36+. Resolve in schema alignment PR.

### Near-term (analytics layer buildout)

4. **Implement config-driven fee macros.** `get_total_fee_expr()` and `get_l1_fee_estimate_expr()` using `consensus_mechanism` from chain seed.

5. **~~Build unified decoded events model.~~** DONE. `fact_evm_decoded_events` exists at `models/core/evm/fact_evm_decoded_events.sql`.

6. **~~Build unified token transfers model.~~** DONE. `fact_evm_token_transfers` exists at `models/core/evm/fact_evm_token_transfers.sql`. Driven by `gold_events_metadata` (event_category = 'token_transfer') and `daily_token_prices_by_chain` for pricing.

7. **Build chain-specific fee specialty models.** `fact_arbitrum_timeboost_fees`, `fact_arbitrum_l1_data_cost`, etc. These read from unified tables, not from separate per-chain pipelines.

### Ongoing (as chains are added)

8. **Per chain: RAW→Gold models + seed entries.** The standardized part.
9. **Per chain: Chain-specific specialty models only if unique mechanics exist.** Most chains need nothing beyond Gold + seeds.

---

## Risk Assessment

| Risk | Likelihood | Impact | Mitigation |
|------|-----------|--------|------------|
| MERGE performance at trillion-row scale | Medium | Medium | Incremental predicates + hash-based filtering scope MERGE. Warehouse sizing handles throughput. Monitor MERGE durations per chain. |
| Schema drift in per-chain Gold models | Low | High | All Gold models follow identical 24-column pattern. Unified UNION ALL enforces alignment at compile time — mismatched schemas fail, not silently drift. |
| Fee macro becomes complex with many chain types | Low | Low | Currently 4 branches (L1, OP Stack, Nitro, ZK). New chain types are rare (~1/year). Each branch is 1-2 lines. |
| Cross-chain dependency models grow complex | Medium | Medium | Keep these as simple, focused models. Each handles one dependency (e.g., Ethereum→Arbitrum L1 cost). Don't try to generalize prematurely. |
| Consumer confusion about `tx_fee` semantics | Medium | Medium | Document `tx_fee` semantics per chain type in schema.yml. Provide `get_total_fee_expr()` macro as the recommended way to compute total fees. |
| Unified decoded events becomes a bottleneck | Medium | High | Largest table in the pipeline. Ensure proper clustering, incremental strategy, and warehouse sizing. Consider partitioning by chain if MERGE performance degrades. |

---

## Summary

The unified EVM approach earns its place because **80-90% of downstream processing is genuinely chain-agnostic**. Event decoding, token transfers, stablecoin metrics, DEX volumes, bridge events, and native transfers all follow the same logic regardless of chain. Duplicating this across 28 (and growing) chains recreates the legacy problem of model proliferation, schema drift, and maintenance burden.

Fee economics is the bounded exception. It requires chain-type-aware logic, but this is concentrated in one config-driven macro with ~4 branches — not 28 per-chain models. Chain-specific specialty models (timeboost, L1 data cost, epoch rewards) exist only where genuinely unique mechanics demand them, and they read from the unified tables rather than maintaining parallel pipelines.

The architecture is:
- **Unify** where logic is chain-agnostic (most downstream processing)
- **Config-drive** where logic varies by chain type (fee calculation)
- **Per-chain model** only where logic is unique to one chain (specialty analytics)
- **Dimension tables** (seeds) drive chain-specific behavior wherever possible

Adding chain #29 should be: Gold models + seed entries + maybe one config line. Not 20 models.

---

## Pre-Decoded Event Data Patterns

Some chains have nonstandard token standards or synthetic events that can't be decoded by the standard ABI decode UDF. These are pre-decoded at Bronze and flow through the pipeline via `additional_chain_metadata:decoded_event_data`.

### The contract

Bronze models that produce pre-decoded events build `additional_chain_metadata` directly with a standard structure:

```sql
object_construct_keep_null(
    'decoded_event_data', object_construct_keep_null(
        'event_type', '<type>',           -- 'tip20_transfer', 'genesis_transfer', etc.
        'decoded_log', object_construct(   -- matches decode_evm_event_log UDF output
            'from', <address>,
            'to', <address>,
            'value', <amount>
        )
    )
) as additional_chain_metadata
```

The unified decoded events layer checks for this key. If present, it skips the UDF decode and uses the pre-decoded payload. The structure is built once at Bronze — never repacked at later layers.

### Two patterns, same output

| Pattern | When to use | How Bronze produces | How Silver consumes | Example |
|---------|------------|--------------------|--------------------|---------|
| **UNION ALL tack-in** | New synthetic rows (events that don't exist in the base event stream) | Bronze model produces complete event rows with `additional_chain_metadata` | Silver UNIONs ALL synthetic rows with regular events | Optimism genesis stablecoin balances (~178K synthetic Transfer events) |
| **LEFT JOIN enrichment** | Supplementary data for existing events (the event exists, but needs decoded data attached) | Bronze model produces `additional_chain_metadata` as a column | Silver LEFT JOINs and uses `COALESCE(enrichment.additional_chain_metadata, base.additional_chain_metadata)` | Tempo TIP-20 transfers (enshrined stablecoin standard with pre-decoded data in separate parquet) |

Both patterns produce the same `decoded_event_data` domain structure. The unified decoded events layer consumes them identically — it doesn't need to know which pattern produced the data.

### Design principles

1. **Build the final structure once at Bronze.** No intermediate columns (e.g., `override_decoded_log`), no repacking at Silver. Bronze owns the structure; Silver assembles.
2. **Silver uses COALESCE for LEFT JOIN enrichment.** `COALESCE(enrichment.additional_chain_metadata, base.additional_chain_metadata)` — enrichment takes precedence, falls back to base. Generalizes to cases where both base and enrichment have metadata.
3. **Silver uses UNION ALL for tack-in data.** Synthetic rows already carry their `additional_chain_metadata` — Silver just appends them.
4. **`decoded_log` keys match UDF output.** The pre-decoded payload uses the same key names as the standard decode UDF (`from`, `to`, `value` for Transfer events). Downstream consumers handle both identically.

---

## Related Documents

- [l1_fee Gold Schema Analysis](l1_fee_gold_schema_analysis.md) — Why `l1_fee` was dropped as a promoted column; `additional_chain_metadata` VARIANT passthrough decision
- [Arbitrum Migration Validation Report](arbitrum_migration_validation_report.md) — Fee economics deep dive, treasury formula, batch poster contracts, ArbOS system address
- [Tempo Migration Validation Report](tempo_migration_validation_report.md) — TIP-20 LEFT JOIN enrichment pattern (reference for pre-decoded event data)
- [Optimism Migration Validation Report](optimism_migration_validation_report.md) — Genesis UNION ALL tack-in pattern (reference for synthetic event data)
