> **📍 Scope note:** This document is part of the legacy→parity audit (Phase 2 context). The **current ratified production-flavor design** lives at [`../flavors/`](../flavors/) — start there for the canonical view. Navigation: [`../INDEX.md`](../INDEX.md). Summary: parity ≡ legacy `_all` filter recreation; nextgen `_raw` is a new unfiltered cut; **we ship both `_raw` + `_scrubbed`**. `_artemis` and `_p2p` are marked for retirement from QH/production consumption (legacy facts retained for historical reference). Related PRs: #4724 (D1), #4727 (bootstrap), #4733 (flavor docs), #4731 (skill). See [`../sunset_decisions_log.md`](../sunset_decisions_log.md) for chronological ratifications. **Implementation context:** this doc details the parity-cube fold-in fix. Post-Phase-2 ratify, this spec becomes the blueprint for `_scrubbed` flavor's filter set (Phase 3 flavor design — see `../flavors/scrubbed.md`).

---

# Minimal parity-cube fix shape

**Purpose:** the smallest dbt change that closes the USDe drift (and the generalizable premint pattern) for ETH parity comparison.

**Source:** Samir Lens 4 implementation findings. Revised post-Chris-ratify on "replicate with nextgen assets, likely via protocol contracts."

---

## §1 — The fix mounts on Bolton's Option X, not on a separate parity-cube macro change

Bolton's Lens 2 [`../nextgen_architecture/option_x_recommendation.md`](../nextgen_architecture/option_x_recommendation.md) lays out the architectural path:

- **Part 1 (data):** populate `contract_type='premint'` rows in `gold_protocol_contracts` for EVM premint contracts (initial scope: Ethena MintingV2 + the legacy ETH premint set).
- **Part 2 (consumer):** extend the EVM enriched view's `contract_type IN ('treasury','bridge')` predicates to `IN ('treasury','bridge','premint')` at 5 sites.

That's the schema architecture. **My implementation-path lens lands on the same fix shape from a different angle** — because Part 2 of Option X already covers the parity-cube fix.

### Why the parity cube needs nothing if Part 2 lands

The parity cube ([`../../../../models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics.sql`](../../../../models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics.sql)) reads from `vw_evm_token_transfers_labeled`, which passes through `tt.*` from `vw_evm_token_transfers_enriched`. The enriched view computes:

```sql
-- nextgen_dbt/models/core/evm/vw_evm_token_transfers_enriched.sql:87-96 (current state)
(
    pc_from.contract_address is not null
    and pc_from.parent_contract_address = tt.contract_address
    and pc_from.contract_type in ('treasury', 'bridge')
) as is_from_reserve_address,

(
    pc_to.contract_address is not null
    and pc_to.parent_contract_address = tt.contract_address
    and pc_to.contract_type in ('treasury', 'bridge')
) as is_to_reserve_address,
```

When Option X Part 2 extends the predicate to `IN ('treasury', 'bridge', 'premint')`, these flags automatically TRUE-up for the new premint rows. The flags propagate through the labeled view to the parity cube's input.

**The parity-cube SQL needs zero changes** — the predicate-extension at the enriched view layer cascades transparently.

### The one parity-side question

Are the parity cube's `sum(amount_usd_legacy)` aggregations correctly EXCLUDING `is_from/to_reserve_address` rows in the legacy-mirror semantic? Checking [`../../../macros/comparison/legacy_all_filter.sql`](../../../macros/comparison/legacy_all_filter.sql):

- Phase 1: COALESCE-to-1 priced → `amount_usd_legacy`
- Phase 2: `where amount_usd_legacy > 0`

**It doesn't zero out reserve_address rows.** Legacy's `agg_chain_stablecoin_transfers` ETH branch sets `transfer_volume = 0` when `is_mint OR is_burn`, where `is_mint = (from = 0x0 OR from IN premint_addresses)`. Downstream `stablecoin_metrics_all` filters `where transfer_volume > 0`, so premint rows are excluded from the legacy sum.

**Conclusion:** Option X Part 2 makes the flags correct. The parity cube ALSO needs to zero out `amount_usd_legacy` on those rows so the legacy-mirror sum matches. **One additional line in `legacy_all_filter`'s Phase 1 CTE.**

---

## §2 — The proposed diff

In [`../../../macros/comparison/legacy_all_filter.sql`](../../../macros/comparison/legacy_all_filter.sql) Phase 1 CTE — change `amount_usd_legacy` from a flat coalesce to a case expression:

```jinja
with stablecoin_transfers_priced as (
    select
        {{ source_alias }}.* exclude (amount_usd),
        case
            when {{ source_alias }}.is_from_reserve_address
                 or {{ source_alias }}.is_to_reserve_address
                then 0.0  -- legacy mirror: zeros transfer_volume on premint/treasury/bridge rows
            else coalesce({{ source_alias }}.amount_usd, {{ source_alias }}.amount_native)
        end as amount_usd_legacy
    from {{ source_ref }} {{ source_alias }}
    where ...  -- existing filter chain unchanged
)
```

Existing Phase 2 `where amount_usd_legacy > 0` drops the zeroed rows. Mirrors legacy verbatim.

### Diff size

| Path | Files | Lines added | Lines removed | Schema change |
|------|-------|-------------|---------------|---------------|
| Option X Part 2 (Bolton's existing dispatch) | 2 (`vw_evm_token_transfers_enriched.sql` + `vw_evm_address_balances_enriched.sql`) | ~5 (one literal added to each predicate site) | 0 | None |
| Lens 4 add-on (this section) | 1 (`macros/comparison/legacy_all_filter.sql`) | ~4 | ~1 | None |
| Total Phase 1 ETH | 3 files | ~9-12 LOC | ~1-2 LOC | None |

Both are pure-additive single-PR changes. Together they close the USDe drift loop on the parity side.

---

## §3 — Why this beats v1 NOT-EXISTS shape (deprecated, preserved for record)

The original v1 of Samir Lens 4 (pre-Chris-ratify) proposed a `NOT EXISTS` join from `legacy_all_filter` directly to `models/staging/ethereum/fact_ethereum_stablecoin_premint_addresses.sql` (legacy hand-curated staging table). Chris ratified that direction is wrong: "we do NOT want to do this. we want to replicate with nextgen assets, likely via protocol contracts."

The Option X + Lens-4 add-on path satisfies all three of Chris's requirements:

1. **Nextgen assets only:** consumes `gold_protocol_contracts` (nextgen dim) via the existing `pc_from/pc_to` LEFT JOINs in `vw_evm_token_transfers_enriched`.
2. **Treasury/premint categorization aligned in the dim:** Option X Part 1 seeds the right `contract_type='premint'` rows.
3. **Mirror legacy logic using these categorizations:** the `case when is_from_reserve_address OR is_to_reserve_address then 0.0` mirrors legacy's `case when is_mint or is_burn then 0` verbatim, using nextgen-native flags.

---

## §4 — Per-chain dispatch (Peter Lens 1 link)

Legacy per-chain dispatch in `agg_chain_stablecoin_transfers` is NOT uniform. The ethereum branch uses `from/to IN premint_addresses` only; the tron branch uses BOTH `premint_addresses` AND `bridge_addresses`; sei has a different elif arm. Path M / F / H ratify needed:

- **Path M (mirror verbatim):** parity replicates legacy's per-chain dispatch quirks.
- **Path F (fix at fold-in):** parity uses uniform premint+bridge classification across all chains.
- **Path H (hybrid):** mirror today, narrow as legacy bugs land.

The Lens 4 add-on in §2 (the `legacy_all_filter` case expression) does NOT differentiate by chain. **That implicitly chooses Path F.** If Path M is required, the case expression needs a chain-aware variant.

For ETH-only Phase 1, the chain-uniformity question doesn't matter — only ETH rows materialize. The decision becomes load-bearing when Phase 2 expands the gate.

---

## §5 — Reviewer routing

- **Porter** — dbt logic mechanics.
- **Bolton** — semantic verification: confirm the `is_from_reserve_address` flag captures the right set after Option X Part 2 lands.

NOT Peter — his Lens 1 already informed this PR's shape; he's a consumer of the verdict.

---

## §6 — Open questions surfaced

See [`../synthesis/open_questions.md`](../synthesis/open_questions.md) "From Lens 4 (Samir)" for the Lens-4-specific synthesis questions, including the v1-NOT-EXISTS path deprecation, the chain-uniformity question, and the bridge vs treasury vs premint granularity question.

---

## Cross-references

- [`source_data_ingestion.md`](source_data_ingestion.md) — where do `contract_type='premint'` rows come from? (Option X Part 1.)
- [`cross_fleet_sync.md`](cross_fleet_sync.md) — gokustats-back-end / Dagster / dbt sequencing for this PR shape.
- [`backwards_compat_rollout.md`](backwards_compat_rollout.md) — Phase 1 ETH-only via `metrics_enabled_chains` gate; Phase 2 expansion.
- [`sequencing.md`](sequencing.md) — when to merge relative to R1 / R5 / Peter's Step 5.
- [`../nextgen_architecture/option_x_recommendation.md`](../nextgen_architecture/option_x_recommendation.md) — Bolton Lens 2 architecture call.
- [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md) — Peter Lens 1 per-chain asymmetry inventory.
