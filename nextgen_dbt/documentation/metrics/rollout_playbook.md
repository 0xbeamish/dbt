> **📍 Scope note:** This document is part of the legacy→parity audit (Phase 2 context). The **current ratified production-flavor design** lives at [`flavors/`](flavors/) — start there for the canonical view. Navigation: [`INDEX.md`](INDEX.md). Summary: parity ≡ legacy `_all` filter recreation; nextgen `_observed` is the unfiltered cut; **we ship both `_observed` + `_filtered`**. `_artemis` and `_p2p` are marked for retirement from QH/production consumption (legacy facts retained for historical reference). Related PRs: #4724 (D1), #4727 (bootstrap), #4733 (flavor docs), #4731 (skill). See [`sunset_decisions_log.md`](sunset_decisions_log.md) for chronological ratifications. **§F note:** the parity-cube fold-in operationalizes Fork F for cent-perfect legacy-comparison signal. Production-cube flavor design is separate (see `flavors/`).

---

# Per-chain parity-rollout playbook

**Purpose:** operational playbook for migrating legacy premint/bridge/peg_stability_mechanism addresses into nextgen `gold_protocol_contracts` + folding the methodology into the parity cube. Per-chain pattern; ETH first (Phase 1), arbitrum + 15 others uniformly (Phase 1a).

**Source:** Chris's ratify (steps surfaced) + 4-fork ratify + multi-lens findings (Peter Lens 1 + Bolton Lens 2 + Joanna Lens 3 + Samir Lens 4 diff estimate).

**Format ratification:** markdown first. Promote to `/skill` once ETH + Phase 1a have proven the sequence empirically.

This playbook codifies Fork F (Fix-on-Fold-in, per [`decisions_log.md`](decisions_log.md) 2026-05-14 entry). Each chain follows the same 7-step sequence; ETH worked example below.

---

## §A — SOURCE OF TRUTH MAPPING

For each chain, map legacy dim tables → nextgen `contract_type` + `contract_subtype` values. Legacy is the bootstrap universe (Fork B=B1 per [`decisions_log.md`](decisions_log.md)).

### Legacy dim tables

Per-chain pattern: `PC_DBT_DB.PROD.FACT_<CHAIN>_STABLECOIN_<PREMINT|BRIDGE>_ADDRESSES`. Both tables share the same 2-column shape (`contract_address`, `premint_address`). Source dbt models at [`../../models/staging/<chain>/fact_<chain>_stablecoin_<premint|bridge>_addresses.sql`](../../models/staging/).

See [`dim_tables_by_chain/`](dim_tables_by_chain/) for per-chain file references + row counts.

### Nextgen contract_type mapping

Per Fork C resolution (`decisions_log.md` 2026-05-14):

| Legacy semantic | Nextgen `contract_type` | Nextgen `contract_subtype` |
|---|---|---|
| Tether-style issuer treasury | `treasury` | `reserve` or `primary_reserve` |
| Protocol minter module (e.g., Ethena MintingV2) | `treasury` | `minter` |
| Curve LLAMMA controller (peg_stability_mechanism) | `peg_stability_mechanism` | (NULL initially) |
| Bridge contract | `bridge` | `wormhole` / `layerzero_oft` / `circle_cctp` / `stargate` / `axelar` / canonical bridge when known; NULL acceptable when unknown |

`'premint'` stays in the `contract_type` enum as legacy backward-compat. **New entries: use `'treasury'` + appropriate `contract_subtype` going forward.** See [`../../models/dimensions/protocol_contracts/README.md`](../../models/dimensions/protocol_contracts/README.md) §"Treasury/Bridge/Peg-Stability-Mechanism Umbrella for Parity Logic" for the canonical pattern.

### ETH worked example (Phase 1)

26 rows total — 17 premint + 9 bridge. Mapping:

| Source row group | Count | → nextgen `contract_type` | → `contract_subtype` |
|---|---:|---|---|
| Tether USDT un-released supply (`0xdac17f958d2ee523a2206206994597c13d831ec7` / 1 premint) | 1 | `treasury` | `reserve` |
| Ethena MintingV2 USDe (`0x4c9edd5852cd905f086c759e8383e09bff1e68b3` / 1 premint, contract `0x5d3a1ff2...ef34`) | 1 | `treasury` | `minter` |
| Curve LLAMMA controllers crvUSD (`0xf939e0a03fb07f59a73314e73794be0e57ac1b4e` / 15 premint addresses) | 15 | `peg_stability_mechanism` | (NULL) |
| USDT bridge addresses | 8 | `bridge` | bridge-protocol name when known; NULL otherwise |
| USDS bridge address (1) | 1 | `bridge` | bridge-protocol name when known; NULL otherwise |

Total ETH seed PR adds: 26 rows. Plus the Ethena MintingV2 single-row reclassification — update protocol_code to `ethena` + subtype to `minter`.

### Non-ETH chains (Phase 1a)

Same pattern. See per-chain stubs in [`dim_tables_by_chain/`](dim_tables_by_chain/). Each non-ETH chain typically has 1-3 rows; total Phase 1a scope = 16 chains × ~1-3 rows = ~30-50 rows across the sweep.

---

## §B — DEDUPE CHECK

For each candidate row, verify it's not already in nextgen before adding.

### Per-row check (pre-PR)

For each candidate `(chain, address)` pair from §A:

1. **Grep the seed CSV:** `grep -i ",<chain>,<address>," nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv`
2. **Query the gold dim** (read-only Snowflake): `SELECT chain, contract_address, protocol_code, contract_type, contract_subtype, is_current FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS WHERE LOWER(contract_address) = LOWER('<address>') AND chain = '<chain>' AND is_current = TRUE;`
3. **Decision tree:**
 - **Row does not exist:** add to seed CSV with the §A mapping.
 - **Row exists with correct classification:** skip.
 - **Row exists with different classification:** update in seed CSV (silver SCD2 handles via the existing retire-flag pattern post-#4516).

### Canonical reclassification case (Solana 'premint' rows)

All 16 `contract_type='premint'` rows in `gold_protocol_contracts` today are on Solana. Under Fork C=C5, these reclassify from `premint` to `treasury` + appropriate `contract_subtype` over time.

Phase 1 (ETH) doesn't touch the Solana rows. Phase 1a's Solana sweep DOES.

### Anchor case (Ethena MintingV2 on Ethereum)

Row exists today as `(unknown, treasury, treasury)`. ETH seed PR updates this row:

```diff
- ethereum,0x5d3a1ff2b6bab83b63cd9ad0787074081a52ef34,unknown,treasury,treasury,...
+ ethereum,0x5d3a1ff2b6bab83b63cd9ad0787074081a52ef34,ethena,treasury,minter,...
```

Silver SCD2 closes prior version; gold serves the updated classification.

---

## §C — CONTRACT-COVERAGE VALIDATION

Per-chain row-count parity check between legacy dim + nextgen dim. **MUST pass before parity-cube fold-in.**

### Validation queries (read-only Snowflake)

For each chain in scope, run after the seed PR lands and silver SCD2 has materialized:

**Premint / treasury parity:**
```sql
WITH legacy AS (SELECT COUNT(*) AS legacy_premint_count FROM PC_DBT_DB.PROD.FACT_<CHAIN>_STABLECOIN_PREMINT_ADDRESSES),
nextgen AS (SELECT COUNT(*) AS nextgen_treasury_count FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS WHERE chain = '<chain>' AND is_current = TRUE AND contract_type IN ('treasury', 'peg_stability_mechanism'))
SELECT legacy.legacy_premint_count, nextgen.nextgen_treasury_count, legacy.legacy_premint_count - nextgen.nextgen_treasury_count AS delta FROM legacy, nextgen;
```

**Bridge parity:**
```sql
WITH legacy AS (SELECT COUNT(*) AS legacy_bridge_count FROM PC_DBT_DB.PROD.FACT_<CHAIN>_STABLECOIN_BRIDGE_ADDRESSES),
nextgen AS (SELECT COUNT(*) AS nextgen_bridge_count FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS WHERE chain = '<chain>' AND is_current = TRUE AND contract_type = 'bridge')
SELECT legacy.legacy_bridge_count, nextgen.nextgen_bridge_count, legacy.legacy_bridge_count - nextgen.nextgen_bridge_count AS delta FROM legacy, nextgen;
```

### Pass criteria

- **Counts match exactly:** seed PR is complete; proceed to fold-in.
- **Counts don't match:** EITHER add missing rows in a follow-up seed PR OR document why. Resolution required before fold-in.

### Known asymmetries

These 4 chains will have legacy count > nextgen count post-migration if Fork F is honored bit-for-bit:

| Chain | Asymmetry | Decision per Fork F |
|---|---|---|
| sei | premint dim has 1 row but labels-macro elif doesn't include sei → legacy doesn't zero | Fix-on-fold-in: ADD the sei row to nextgen seed; parity surface corrects the $897 leak. |
| avalanche | premint dim has 1 row, in labels-macro elif but NOT transfers-macro elif | Fix-on-fold-in: ADD; parity surface corrects the ~$361M/mo USDT impact. |
| polygon | same as avalanche shape | Fix-on-fold-in: ADD; latent (no current impact). |
| arbitrum | bridge dim has 1 row, only consumed by bridge-supply silver → $3.75B fake supply + $6.52B/mo fake transfer | Fix-on-fold-in: ADD; parity surface corrects (biggest single asymmetry). |

---

## §D — SUBTYPE ASSIGNMENT

Recipe for mapping legacy semantic → nextgen `contract_subtype` value. Uses the existing schema enum at [`../../models/dimensions/protocol_contracts/gold/schema.yml`](../../models/dimensions/protocol_contracts/gold/schema.yml) lines ~95-96.

### Treasury subtypes

| Legacy context | Recommended `contract_subtype` |
|---|---|
| Tether un-released supply / Circle USDC reserve | `reserve` |
| Designated primary reserve | `primary_reserve` |
| Protocol mint-burn module (Ethena MintingV2, USDS minter, etc.) | `minter` |
| Protocol-owned liquidity / treasury-controlled LP positions | `protocol_owned_liquidity` |

### Peg-Stability-Mechanism Subtype

NULL initially. Sub-classification (e.g., `llamma_controller`, `arbitrage_peg_stability_mechanism`) is a future schema-enum extension if needed.

### Bridge subtypes

When known: `wormhole` / `layerzero_oft` / `circle_cctp` / `stargate` / `axelar` / `across` / `hyperlane` / `chainlink_ccip` / `canonical_bridge`. NULL acceptable when unknown.

### Decision priority

If a row could plausibly be either `treasury` or `peg_stability_mechanism`, prefer `peg_stability_mechanism` ONLY when the contract algorithmically manages peg stability. Passive holding addresses (even when issuer-controlled) are `treasury`.

---

## §E — PER-CHAIN SEED PR

Small PR adding rows to `protocol_contracts_seed.csv`. One PR per chain.

### PR title pattern

`seed(protocol_contracts): add <chain> treasury+bridge+peg_stability_mechanism rows for parity rollout`

### PR body skeleton

```markdown
## Summary

Phase <1 or 1a> — adds <N> rows to `protocol_contracts_seed.csv` for `<chain>`. Bootstrap from legacy `fact_<chain>_stablecoin_<premint|bridge>_addresses` per Fork F.

## Row breakdown

| Group | Count | `contract_type` | `contract_subtype` |
|---|---|---|---|
| Tether USDT reserve | 1 | treasury | reserve |
| ... | ... | ... | ... |

## Validation

`metrics/rollout_playbook.md` §C validation queries:
- legacy premint count: N
- nextgen treasury+peg_stability_mechanism count post-merge: N (expected match)
- legacy bridge count: M
- nextgen bridge count post-merge: M (expected match)

## Reviewer routing

- Porter (dbt-logic check)
- Bolton (semantic-layer sanity)
```

### Sequencing

- **Phase 1 — ETH seed PR.** 26 rows + 1 reclassification. Reviewer attention concentrated; ETH lessons inform Phase 1a.
- **Phase 1a — chain-by-chain sweep.** Arbitrum first (captures the $3.75B asymmetry); then the 15 others uniformly.

### Cross-link to decisions_log

Each PR description should cite the Fork F + Fork B1 entries in [`decisions_log.md`](decisions_log.md) as the canonical decision source.

---

## §F — PARITY-CUBE FOLD-IN PR (one PR after all ETH seed rows land)

Implementation pattern per Bolton Option X Part 2 + Samir Lens 4.

### Files changed (historical record — Phase 3 Option B shipped via PR #4804)

> **Status:** This section captured the originally-proposed Option X Part 2 diff. The actual implementation (Phase 3 Option B two-filter anti-join) replaced the parity-cube path with row-level circulation flags + a junction crosswalk. The current artifacts are listed below for reference; see [`decisions/2026-05-19-phase3-option-b-two-filter-antijoin.md`](decisions/2026-05-19-phase3-option-b-two-filter-antijoin.md) for the ratified design.

- [`../../models/core/evm/vw_evm_token_transfers_enriched.sql`](../../models/core/evm/vw_evm_token_transfers_enriched.sql) — now uses `scrubbed_exclusion_contract_types()` macro at lines 119, 141, 186, 203 (5-value list) paired with `scrubbed_exclusion_relationship_types()` against `gold_protocol_contracts_token_relationships`.
- [`../../models/core/evm/vw_evm_address_balances_enriched.sql`](../../models/core/evm/vw_evm_address_balances_enriched.sql) — same macro-driven predicate.
- [`../../macros/comparison/scrubbed_exclusion_contract_types.sql`](../../macros/comparison/scrubbed_exclusion_contract_types.sql) — IN-list of exclusion contract types (`treasury`, `bridge`, `peg_stability_mechanism`, `premint`, `wrapper`).
- [`../../macros/comparison/scrubbed_exclusion_relationship_types.sql`](../../macros/comparison/scrubbed_exclusion_relationship_types.sql) — IN-list of exclusion relationship types.
- Production cubes under [`../../models/metrics/evm/cubes/`](../../models/metrics/evm/cubes/) — emit paired `_observed` + `_filtered` columns directly; no separate parity cube exists.

### Implementation steps (historical — replaced by Option B)

1. ~~Extend EVM enriched view predicate at 5 sites.~~ Replaced by `scrubbed_exclusion_contract_types()` macro emitting a 5-value IN-list.
2. ~~Rename consumer flag `is_reserve_address` → `is_circulating`.~~ Replaced by `is_from_address_circulating` / `is_to_address_circulating` derived flags (Phase 3 Option B).
3. ~~Update parity cube SQL.~~ Parity cubes retired; paired `_observed` + `_filtered` columns landed on the production cubes via the wide-cube refactor.

### Estimated diff

~9-12 LOC across 2-3 files. Larger if the consumer-flag rename touches more downstream views than the 5 enriched-view sites.

### Reviewer routing

- Porter (dbt-logic correctness)
- Peter (legacy-archaeology sanity)
- Bolton (semantic-layer review)

### Sequencing

- **Phase 1:** lands AFTER the ETH seed PR (§E Phase 1) lands AND §C validation passes for ETH.
- **Phase 1a:** the same fold-in PR works for non-ETH chains once their seed rows land; no additional fold-in PR per chain.

---

## §G — VERIFICATION

Post-rollout, query `agg_comparison_chain_contract_date` for the chain. Confirm drift falls within tolerance.

### Tolerance per metric

Per `validation_thresholds.yml`:

| Metric | Tolerance band |
|---|---|
| `stablecoin_transfer_volume_all` | cent-perfect (warn 0.001 / fail 0.005) |
| `stablecoin_transfer_volume_p2p` | cent-perfect (warn 0.001 / fail 0.005) |
| `stablecoin_supply` | cent-perfect (warn 0.0005 / fail 0.0025) |
| `stablecoin_dau` | ±5% (warn 0.01 / fail 0.03) |
| `stablecoin_tokenholder_count` | ±15% (warn 0.10 / fail 0.30) — pending Phase 2 |

### Validation query (read-only Snowflake)

```sql
SELECT block_date, contract_address, metric, legacy_value, nextgen_value,
 (nextgen_value - legacy_value) / NULLIF(legacy_value, 0) AS rel_diff, status_legacy_vs_raw
FROM CORE.QUALITY_HUB.AGG_COMPARISON_CHAIN_CONTRACT_DATE
WHERE chain = '<chain>'
 AND block_date >= DATEADD('day', -30, current_date)
 AND metric IN ('stablecoin_transfer_volume_all', 'stablecoin_supply', 'stablecoin_dau', 'stablecoin_tokenholder_count')
ORDER BY block_date DESC, contract_address, metric;
```

### Pass criteria

- 95%+ of (block_date, contract, metric) rows pass at warn threshold.
- 99%+ pass at fail threshold.
- Drift sign is two-sided.

### Residual investigation

If drift remains after fold-in: per-contract drill-down + per-day drill-down + cross-reference empirical patterns + check for additional legacy dim tables not yet mirrored + escalate to cross-fleet sync.

---

## §H — Per-chain rollout checklist (copyable)

For each chain in Phase 1 + Phase 1a, copy this checklist into the seed PR description:

```markdown
## <chain> parity rollout checklist

### §A — Source of truth mapping
- [ ] Identify legacy premint dim row count: ___
- [ ] Identify legacy bridge dim row count: ___
- [ ] Map each row group to nextgen contract_type + subtype
- [ ] Identify any known asymmetries (sei / avalanche / polygon / arbitrum)

### §B — Dedupe check
- [ ] Grep `protocol_contracts_seed.csv` for each candidate (chain, address) pair
- [ ] Query GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS for same
- [ ] Decision logged per row: add / skip / update

### §E — Seed PR
- [ ] PR opened with title pattern
- [ ] Row breakdown table in PR body
- [ ] Cross-link to decisions_log.md Fork F + Fork B1 entries
- [ ] Porter + Bolton review
- [ ] Merged

### §C — Coverage validation (post-merge)
- [ ] Legacy premint count = nextgen treasury+peg_stability_mechanism count: ___ / ___
- [ ] Legacy bridge count = nextgen bridge count: ___ / ___
- [ ] Known asymmetries documented

### §F — Parity cube fold-in (Phase 1 only)
- [ ] EVM enriched view predicate extended
- [ ] is_circulating flag renamed (positive case)
- [ ] Parity cube SQL updated to filter on is_circulating
- [ ] BSC-USD1 exemption applied
- [ ] Porter + Peter + Bolton review
- [ ] Merged

### §G — Post-fold-in verification
- [ ] Query AGG_COMPARISON_CHAIN_CONTRACT_DATE for the chain (last 30d)
- [ ] 95%+ of rows pass at warn threshold
- [ ] 99%+ of rows pass at fail threshold
- [ ] Drift sign is two-sided
- [ ] Residual gap investigation if needed

### Cleanup
- [ ] Update `dim_tables_by_chain/<chain>.md` with post-rollout row counts
- [ ] Append rollout-completion entry to `decisions_log.md`
```

---

## §I — Cross-references

- [`decisions_log.md`](decisions_log.md) — Fork A/B/C/D ratified state (2026-05-14 entries).
- [`synthesis/next_steps.md`](synthesis/next_steps.md) — full enumeration of paths (now superseded by this playbook for the locked forks).
- [`nextgen_architecture/treasury_premint_semantic_alignment.md`](nextgen_architecture/treasury_premint_semantic_alignment.md) — semantic basis for the umbrella pattern.
- [`nextgen_architecture/option_x_recommendation.md`](nextgen_architecture/option_x_recommendation.md) — Bolton Option X Part 2 (consumer predicate extension).
- [`nextgen_architecture/cross_vm_filter_inconsistency.md`](nextgen_architecture/cross_vm_filter_inconsistency.md) — 5 EVM consumer-predicate sites enumerated.
- [`legacy_methodology/`](legacy_methodology/) — supply-zeroing + transfer-tagging legacy SQL refs.
- [`cross_chain_anchor/`](cross_chain_anchor/) — empirical drift correlation + chain inventory.
- [`dim_tables_by_chain/`](dim_tables_by_chain/) — per-chain legacy dim references.
- [`../../models/dimensions/protocol_contracts/README.md`](../../models/dimensions/protocol_contracts/README.md) §"Treasury/Bridge/Peg-Stability-Mechanism Umbrella for Parity Logic" — canonical schema documentation for the umbrella pattern.
- [`../../contracts/validation_thresholds.yml`](../../contracts/validation_thresholds.yml) — tolerance bands for §G verification.
- [`flavors/migration_from_legacy.md`](flavors/migration_from_legacy.md) — production-cube `_raw` + `_scrubbed` sequencing (separate from this parity-audit playbook).
