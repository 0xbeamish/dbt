# Phase 4 — NEARVM extension (Rainbow + Omni Bridge wrap-mint)

**Ratified:** 2026-05-19
**Status:** Implemented (MERGED)
**PR(s):** #4813
**Related:** [Phase 1 junction crosswalk schema](2026-05-19-phase1-junction-crosswalk-schema.md), [Phase 3 Option B two-filter anti-join](2026-05-19-phase3-option-b-two-filter-antijoin.md), [Phase 4 sequencing middleground](2026-05-19-phase4-sequencing-middleground.md)

## Decision

Extend the Phase 3 EVM crosswalk-based anti-join derivation to the NEAR stablecoin
enriched view. First sub-PR of Phase 4 multi-VM extension — smallest design surface,
no new vocabulary required.

**View migration** (`vw_nearvm_stablecoin_token_transfers_enriched`):

- Adds `is_from_address_circulating` + `is_to_address_circulating` (NOT EXISTS anti-join
  on `gold_protocol_contracts_token_relationships`).
- Migrates `is_supply_increase_release` + `is_supply_decrease_deposit` to the EXISTS
  positive form of the same two-filter anti-join (`scrubbed_exclusion_contract_types()`
  × `scrubbed_exclusion_relationship_types()`).
- Mirrors the EVM Phase 3 SQL shape exactly.
- Legacy `transfer_classification` predicate unchanged — defers to Phase 5 alongside
  EVM `transfer_classification` rewrite.
- Legacy `is_from_reserve_address` / `is_to_reserve_address` retained on descriptive
  `contract_type` for downstream consumers.

**Seed expansion** — empirically verified via `fact_nearvm_stablecoin_token_transfers`
(Omni Bridge `omft.near` has ~1.6B+ USDT/USDC/DAI volume in the last 60 days; Rainbow
Bridge `factory.bridge.near` retains historical wrapped supply):

| File | Adds | Detail |
|---|---|---|
| `protocol_contracts_seed.csv` | 2 bridge factories | `omft.near` (NEAR Omni Bridge) + `factory.bridge.near` (Rainbow Bridge) as `contract_type='bridge'`. `parent_contract_address=NULL` — multi-token factories; per-pair semantics live in the crosswalk. |
| `protocol_contracts_seed.csv` | 6 bridged-token NEP-141 contracts | USDT/USDC/DAI variants under each bridge factory's subaccount namespace (`eth-0x<src>.omft.near` and `<src>.factory.bridge.near`). |
| `protocol_contracts_token_relationships_seed.csv` | 6 wrap-mint rows | One per (bridge factory, bridged-token) pair with `relationship_type='token_wrap_mint'`. Suffix `_mint` encodes `_scrubbed` exclusion per the v1 vocabulary table. |
| `protocols_seed.csv` | 2 protocol entries | `rainbow_bridge` + `near_omni_bridge` — required by `test_protocol_contracts_seed_protocol_code_coverage` to prevent bronze INNER-JOIN silent-drop. |

## Rationale

**NEARVM is the cheapest Phase 4 extension** per the multi-VM prescope:

- **Address shape is lowercase canonical** (same handling as EVM); no case-preserve
  carve-out needed.
- **Existing v1 vocabulary covers all known stablecoin semantics:** Rainbow Bridge +
  Omni Bridge map to `token_bridge_lock` (Ethereum-side lock) + `token_wrap_mint`
  (NEAR-side mint). No new `relationship_type` value required.
- **Empirical magnitude justifies the work.** Omni Bridge `omft.near` has ~1.6B+
  USDT/USDC/DAI volume in the last 60 days; under the legacy `contract_type IN
  ('treasury', 'premint')` filter pattern, these transfers leak into `_scrubbed`
  metrics. The crosswalk extension correctly excludes them.

**Why `token_wrap_mint` (not `token_bridge_lock`) on the NEAR side:**

Bridge factories on NEAR (Rainbow's `factory.bridge.near`, Omni's `omft.near`) are
**mint authorities** for the bridged-token representation on NEAR — they mint the
wrapped variant when the corresponding token is locked on the source chain. The
relationship is "this factory CAN mint this wrapped token," which is structurally a
wrap-mint authority, not a bridge lock.

The corresponding source-side row (e.g., Rainbow Bridge contract on Ethereum holding
USDC) would carry `relationship_type='token_bridge_lock'` — opposite endpoint, opposite
direction. The Phase 4 NEARVM PR adds the NEAR-side rows; the source-side multi-bridge
backfill (Joanna's prescope) adds the Ethereum-side rows in a follow-up.

**Why `parent_contract_address=NULL` on the bridge factories:**

Multi-token factories. `omft.near` and `factory.bridge.near` each mint several wrapped
stablecoins (USDT, USDC, DAI). The legacy single-value `parent_contract_address` column
cannot express that one-to-many relationship; the crosswalk does, via one row per
(factory, wrapped-token) pair. Leaving `parent_contract_address=NULL` prevents future
auto-migration runs from emitting an incorrect single-token row.

## Alternatives considered

- **Use `token_bridge_lock` on the NEAR side** (treating bridge factories as
  symmetrical to source-chain bridge contracts). Rejected — the NEAR-side factories
  mint the wrapped representation; they don't hold locked source-chain inventory.
  `token_wrap_mint` is the semantically correct value.
- **Introduce a new `relationship_type` like `bridge_factory_mint_authority`** for
  NEAR-specific patterns. Rejected — the v1 enum's `token_wrap_mint` already encodes
  the right semantic. New enum values raise schema-governance cost without analytical
  benefit.
- **Defer NEARVM to after SVM + XRPL.** Rejected — NEARVM has the lowest gating
  surface (no new design questions); shipping it first establishes the multi-VM
  pattern precedent for the more-complex extensions.
- **Single bridge-factory row per bridge** (no per-token expansion). Rejected — the
  whole point of the crosswalk is per-pair semantics. One row per (factory,
  wrapped-token) pair gives Phase 3 anti-join correct per-token resolution.

## Implementation

- **View migration** — `vw_nearvm_stablecoin_token_transfers_enriched` rewritten
  per the EVM Phase 3 shape. Anti-join on the crosswalk; legacy descriptive flags
  retained for backwards-compat.
- **Seed expansion** — 2 bridge factories + 6 wrapped tokens + 6 crosswalk wrap-mint
  rows + 2 protocol entries.
- **Validation against dev target:**
  - `dbt seed` on 3 seeds — PASS=4
  - `dbt test` on seeds — PASS=16 (unique NK, accepted_values relationship_type,
    protocol_code coverage)
  - `dbt run` bronze→silver→gold protocol_contracts pipeline — PASS=7 (crosswalk
    propagates: bronze 77 rows, silver 68, gold 1 view)
  - `dbt run` enriched view — PASS
  - `dbt test` on enriched view — PASS=7 (incl. `not_null` on new circulation columns
    + supply-impact flags, all on 3-day recent window)

**Claudebot review fold-in:**

1. **not_null on supply-impact flags** — added on 3-day recent window for
   `is_supply_increase_release` + `is_supply_decrease_deposit`, matching the existing
   style on `is_from_address_circulating` / `is_to_address_circulating`.
2. **`peer_chain_id='unknown'` on omft.near** — kept sentinel per the established
   multi-source-bridge convention across the seed (Wormhole, Axelar, hypercore, NEAR
   Omni Bridge all use `'unknown'`). Switching to NULL would diverge from convention.
   Doc updated: `gold/schema.yml` `destination_chain` column doc now explicitly names
   the sentinel convention + multi-source examples.
3. **Cross-pattern correlated-subquery dedup** — separate GH issue filed. Scope:
   12 subqueries across EVM Phase 3 views + NEARVM Phase 4 view. Medium priority;
   natural fold-in moment is XRPL Phase 4 PR.

## Notes / Caveats

- **What this does NOT touch:**
  - No new `relationship_type` values — v1 vocabulary (4-value enum) stretches.
  - No schema changes to `gold_protocol_contracts_token_relationships`.
  - No `parent_contract_address` edits on existing dim rows.
  - `transfer_classification` continues using legacy `contract_type IN ('treasury',
    'premint')` — multi-valued classification migration deferred to Phase 5 alongside
    EVM `transfer_classification` rewrite.
- **Source-side multi-bridge backfill follow-up.** Rainbow + Omni Bridge Ethereum-side
  contracts (holding the locked source-chain inventory) are not added in #4813 —
  scoped to Joanna's multi-bridge EVM backfill prescope, separate Phase 4 PR.
- **Empirical expected divergence post-merge.** NEAR stablecoin `_scrubbed` supply
  should step-change on USDT/USDC/DAI variants where the bridge factory acts as
  from_address/to_address — by design. The wrap-mint rows correctly exclude factory
  holdings from circulating supply.
- **Pre-merge pre-scope** — full semantic analysis at the multi-VM extension prescope
  doc (Bolton's planning notes from 2026-05-19), §2.B NEARVM scope.
