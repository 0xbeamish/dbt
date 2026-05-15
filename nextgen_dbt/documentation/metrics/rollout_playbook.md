# Per-chain parity-rollout playbook

**Purpose:** operational playbook for migrating legacy premint/bridge/pegkeeper addresses into nextgen `gold_protocol_contracts` + folding the methodology into the parity cube. Per-chain pattern; ETH first (Phase 1), arbitrum + 15 others uniformly (Phase 1a).

**Source:** Chris tg 3554 (steps surfaced) + tg 3556 (4-fork ratify) + Peter Lens 1 + Bolton Lens 2 + Joanna Lens 3 + Samir Lens 4 (implementation diff estimate).

**Format ratification (Chris tg 3556):** markdown first. Promote to `/skill` once ETH + Phase 1a have proven the sequence empirically.

This playbook codifies Fork F (Fix-on-Fold-in, per [`decisions_log.md`](decisions_log.md) 2026-05-14 entry). Each chain follows the same 7-step sequence; ETH worked example below.

---

## §A — SOURCE OF TRUTH MAPPING

For each chain, map legacy dim tables → nextgen `contract_type` + `contract_subtype` values. Legacy is the bootstrap universe (Fork B=B1 per [`decisions_log.md`](decisions_log.md)).

### Legacy dim tables (per Joanna Lens 3 inventory)

Per-chain pattern: `PC_DBT_DB.PROD.FACT_<CHAIN>_STABLECOIN_<PREMINT|BRIDGE>_ADDRESSES`. Both tables share the same 2-column shape (`contract_address`, `premint_address`). Source dbt models at [`../../models/staging/<chain>/fact_<chain>_stablecoin_<premint|bridge>_addresses.sql`](../../models/staging/).

See [`dim_tables_by_chain/`](dim_tables_by_chain/) for per-chain file references + row counts (currently stub files for 16 chains; Peter Lens 1 + Joanna Lens 3 fold-ins fill detail).

### Nextgen contract_type mapping

Per Fork C resolution (`decisions_log.md` 2026-05-14):

| Legacy semantic | Nextgen `contract_type` | Nextgen `contract_subtype` (per existing schema enum) |
|---|---|---|
| Tether-style issuer treasury (e.g., Tether un-released supply, Circle USDC reserve) | `treasury` | `reserve` or `primary_reserve` |
| Protocol minter module (e.g., Ethena MintingV2) | `treasury` | `minter` |
| Curve LLAMMA controller (pegkeeper) | `pegkeeper` | (NULL initially; subtype not required) |
| Bridge contract | `bridge` | `wormhole` / `layerzero_oft` / `circle_cctp` / `stargate` / `axelar` / canonical bridge when known; NULL acceptable when unknown |

`'premint'` stays in the `contract_type` enum as legacy backward-compat. **New entries: use `'treasury'` + appropriate `contract_subtype` going forward.** See [`../../models/dimensions/protocol_contracts/README.md`](../../models/dimensions/protocol_contracts/README.md) §"Treasury/Bridge/Pegkeeper Umbrella for Parity Logic" for the canonical pattern.

### ETH worked example (Phase 1)

26 rows total — 17 premint + 9 bridge. Mapping per Joanna Lens 3 §2 + Peter Lens 1:

| Source row group | Count | → nextgen `contract_type` | → `contract_subtype` |
|---|---:|---|---|
| Tether USDT un-released supply (`0xdac17f958d2ee523a2206206994597c13d831ec7` / 1 premint) | 1 | `treasury` | `reserve` |
| Ethena MintingV2 USDe (`0x4c9edd5852cd905f086c759e8383e09bff1e68b3` / 1 premint, contract `0x5d3a1ff2...ef34`) | 1 | `treasury` | `minter` |
| Curve LLAMMA controllers crvUSD (`0xf939e0a03fb07f59a73314e73794be0e57ac1b4e` / 15 premint addresses) | 15 | `pegkeeper` | (NULL) |
| USDT bridge addresses | 8 | `bridge` | bridge-protocol name when known; NULL otherwise |
| USDS bridge address (1) | 1 | `bridge` | bridge-protocol name when known; NULL otherwise |

Total ETH seed PR adds: 26 rows. Plus the Ethena MintingV2 single-row reclassification (currently `unknown / treasury / treasury` per [`nextgen_architecture/ethena_mintingv2_misclassification.md`](nextgen_architecture/ethena_mintingv2_misclassification.md) — update protocol_code to `ethena` + subtype to `minter`).

### Non-ETH chains (Phase 1a)

Same pattern. See per-chain stubs in [`dim_tables_by_chain/`](dim_tables_by_chain/) for row counts + file refs. Each non-ETH chain typically has 1-3 rows; total Phase 1a scope = 16 chains × ~1-3 rows = ~30-50 rows across the sweep.

---

## §B — DEDUPE CHECK

For each candidate row, verify it's not already in nextgen before adding.

### Per-row check (pre-PR)

For each candidate `(chain, address)` pair from §A:

1. **Grep the seed CSV:**

   ```bash
   grep -i ",<chain>,<address>," nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv
   ```

2. **Query the gold dim** (read-only Snowflake):

   ```sql
   SELECT chain, contract_address, protocol_code, contract_type, contract_subtype, is_current
   FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
   WHERE LOWER(contract_address) = LOWER('<address>')
     AND chain = '<chain>'
     AND is_current = TRUE;
   ```

3. **Decision tree:**
   - **Row does not exist:** add to seed CSV with the §A mapping.
   - **Row exists with correct `contract_type` + `contract_subtype`:** skip (no change needed).
   - **Row exists with different classification:** update in seed CSV (silver SCD2 closes the prior version + opens the new one via the existing retire-flag pattern post-#4516).

### Canonical reclassification case (the 16 Solana 'premint' rows)

Per [`nextgen_architecture/data_coverage_gaps.md`](nextgen_architecture/data_coverage_gaps.md): all 16 `contract_type='premint'` rows in `gold_protocol_contracts` today are on Solana. Under Fork C=C5 (per [`decisions_log.md`](decisions_log.md)), these reclassify from `premint` to `treasury` + appropriate `contract_subtype` over time.

Phase 1 (ETH) doesn't touch the Solana rows. Phase 1a's Solana sweep DOES — the existing 16 rows update from `premint` → `treasury` + subtype during the Solana seed PR; new rows added per the §A mapping.

### Anchor case (Ethena MintingV2 on Ethereum)

Row exists today as `(unknown, treasury, treasury)` per [`nextgen_architecture/ethena_mintingv2_misclassification.md`](nextgen_architecture/ethena_mintingv2_misclassification.md). ETH seed PR updates this row:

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
WITH legacy AS (
    SELECT COUNT(*) AS legacy_premint_count
    FROM PC_DBT_DB.PROD.FACT_<CHAIN>_STABLECOIN_PREMINT_ADDRESSES
),
nextgen AS (
    SELECT COUNT(*) AS nextgen_treasury_count
    FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
    WHERE chain = '<chain>'
      AND is_current = TRUE
      AND contract_type IN ('treasury', 'pegkeeper')  -- premint maps to either depending on subtype
)
SELECT legacy.legacy_premint_count, nextgen.nextgen_treasury_count,
       legacy.legacy_premint_count - nextgen.nextgen_treasury_count AS delta
FROM legacy, nextgen;
```

**Bridge parity:**

```sql
WITH legacy AS (
    SELECT COUNT(*) AS legacy_bridge_count
    FROM PC_DBT_DB.PROD.FACT_<CHAIN>_STABLECOIN_BRIDGE_ADDRESSES
),
nextgen AS (
    SELECT COUNT(*) AS nextgen_bridge_count
    FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
    WHERE chain = '<chain>'
      AND is_current = TRUE
      AND contract_type = 'bridge'
)
SELECT legacy.legacy_bridge_count, nextgen.nextgen_bridge_count,
       legacy.legacy_bridge_count - nextgen.nextgen_bridge_count AS delta
FROM legacy, nextgen;
```

### Pass criteria

- **Counts match exactly:** seed PR is complete; proceed to fold-in.
- **Counts don't match:** EITHER add missing rows in a follow-up seed PR OR document why (e.g., known-stale legacy entries, off-by-one due to Solana reclassification window). Resolution required before fold-in.

### Known asymmetries (per Peter Lens 1 §9)

These 4 chains will have legacy count > nextgen count post-migration if Fork F is honored bit-for-bit (legacy entries that legacy macros don't actually consume):

| Chain | Asymmetry | Decision per Fork F |
|---|---|---|
| sei | premint dim has 1 row but labels-macro elif doesn't include sei → legacy doesn't zero | Fix-on-fold-in: ADD the sei row to nextgen seed; parity surface corrects the $897 leak. |
| avalanche | premint dim has 1 row, in labels-macro elif but NOT transfers-macro elif → legacy zeros supply but doesn't tag transfers | Fix-on-fold-in: ADD; parity surface corrects the ~$361M/mo USDT impact. |
| polygon | same as avalanche shape | Fix-on-fold-in: ADD; latent (no current impact). |
| arbitrum | bridge dim has 1 row, only consumed by bridge-supply silver (not labels or transfers macros) → $3.75B fake supply + $6.52B/mo fake transfer | Fix-on-fold-in: ADD; parity surface corrects (biggest single asymmetry). |

These 4 are deliberate Fork F divergences from legacy — corrected during fold-in. Document in seed PR description.

---

## §D — SUBTYPE ASSIGNMENT

Recipe for mapping legacy semantic → nextgen `contract_subtype` value. Uses the existing schema enum at [`../../models/dimensions/protocol_contracts/gold/schema.yml`](../../models/dimensions/protocol_contracts/gold/schema.yml) lines ~95-96.

### Treasury subtypes

| Legacy context | Recommended `contract_subtype` |
|---|---|
| Tether un-released supply / Circle USDC reserve | `reserve` |
| Designated primary reserve (when there's exactly one canonical reserve) | `primary_reserve` |
| Protocol mint-burn module (Ethena MintingV2, USDS minter, etc.) | `minter` |
| Protocol-owned liquidity / treasury-controlled LP positions | `protocol_owned_liquidity` |

### Pegkeeper subtype

NULL initially. Pegkeeper is umbrella-specific; sub-classification (e.g., `llamma_controller`, `arbitrage_pegkeeper`) is a future schema-enum extension if needed.

### Bridge subtypes

When the bridge protocol is known, use the existing schema enum value at [`../../models/dimensions/protocol_contracts/gold/schema.yml`](../../models/dimensions/protocol_contracts/gold/schema.yml):

- `wormhole` — Wormhole bridge endpoint
- `layerzero_oft` — LayerZero Omnichain Fungible Token
- `circle_cctp` — Circle Cross-Chain Transfer Protocol
- `stargate` — Stargate Finance bridge
- `axelar` — Axelar bridge
- `across` — Across Protocol bridge
- `hyperlane` — Hyperlane bridge
- `chainlink_ccip` — Chainlink CCIP
- `canonical_bridge` — Official protocol bridge

When unknown: NULL is acceptable. Operator can backfill the subtype as new bridge protocols are identified.

### Decision priority

If a row could plausibly be either `treasury` or `pegkeeper`, prefer `pegkeeper` ONLY when the contract algorithmically manages peg stability (e.g., Curve LLAMMA controllers). Passive holding addresses (even when issuer-controlled) are `treasury`.

---

## §E — PER-CHAIN SEED PR

Small PR adding rows to `protocol_contracts_seed.csv`. One PR per chain.

### PR title pattern

`seed(protocol_contracts): add <chain> treasury+bridge+pegkeeper rows for parity rollout`

### PR body skeleton

```markdown
## Summary

Phase <1 or 1a> — adds <N> rows to `protocol_contracts_seed.csv` for `<chain>`. Bootstrap from legacy `fact_<chain>_stablecoin_<premint|bridge>_addresses` per Fork F (per `metrics/decisions_log.md` 2026-05-14 entry).

## Row breakdown

| Group | Count | `contract_type` | `contract_subtype` |
|---|---|---|---|
| Tether USDT reserve | 1 | treasury | reserve |
| ... | ... | ... | ... |

## Validation

`metrics/rollout_playbook.md` §C validation queries:
- legacy premint count: N
- nextgen treasury+pegkeeper count post-merge: N (expected match)
- legacy bridge count: M
- nextgen bridge count post-merge: M (expected match)

## Known asymmetries handled (Fork F fix-on-fold-in)

(per `metrics/legacy_methodology/asymmetries_verified.md` if applicable to this chain)

## Reviewer routing

- Porter (dbt-logic check)
- Bolton (semantic-layer sanity)
```

### Sequencing

- **Phase 1 — ETH seed PR.** 26 rows + 1 reclassification. Reviewer attention concentrated; ETH lessons inform Phase 1a.
- **Phase 1a — chain-by-chain sweep.** Arbitrum first (captures the $3.75B asymmetry); then the 15 others uniformly. Each chain ~1-3 rows; PRs land in parallel once ETH validates clean.

### Cross-link to decisions_log

Each PR description should cite the Fork F + Fork B1 entries in [`decisions_log.md`](decisions_log.md) as the canonical decision source.

---

## §F — PARITY-CUBE FOLD-IN PR (one PR after all ETH seed rows land)

Implementation pattern per Bolton Option X Part 2 + Samir Lens 4.

### Files changed

- [`../../models/core/evm/vw_evm_token_transfers_enriched.sql`](../../models/core/evm/vw_evm_token_transfers_enriched.sql) — extend predicate.
- [`../../models/core/evm/vw_evm_address_balances_enriched.sql`](../../models/core/evm/vw_evm_address_balances_enriched.sql) — extend predicate.
- [`../../models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics.sql`](../../models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics.sql) — filter on `is_circulating`.
- [`../../models/metrics/evm/parity/parity_agg_daily_evm_token_address_metrics.sql`](../../models/metrics/evm/parity/parity_agg_daily_evm_token_address_metrics.sql) — same.
- [`../../models/metrics/evm/parity/parity_agg_daily_evm_token_metrics_chain_token.sql`](../../models/metrics/evm/parity/parity_agg_daily_evm_token_metrics_chain_token.sql) — same.

### Implementation steps

1. **Extend EVM enriched view predicate.** At the 5 sites in `vw_evm_token_transfers_enriched.sql` (lines 87, 96, 123, 129) + `vw_evm_address_balances_enriched.sql` line 64 (per [`nextgen_architecture/cross_vm_filter_inconsistency.md`](nextgen_architecture/cross_vm_filter_inconsistency.md)):

   ```diff
   - and pc_from.contract_type in ('treasury', 'bridge')
   + and pc_from.contract_type in ('treasury', 'bridge', 'pegkeeper', 'premint')
   ```

   `'premint'` stays in the predicate for legacy backward-compat (16 Solana rows that haven't been reclassified yet + any other pre-existing premint rows). Once Phase 1a Solana sweep reclassifies, `'premint'` can be dropped from the predicate in a follow-up PR.

2. **Rename consumer flag `is_reserve_address` → `is_circulating`** with case flipped to positive. Per Fork C C5 (per [`decisions_log.md`](decisions_log.md)). TRUE = normal circulating supply; FALSE = excluded for parity logic.

   ```diff
   -    (... and pc_from.contract_type in ('treasury', 'bridge')) as is_from_reserve_address,
   +    NOT (... and pc_from.contract_type in ('treasury', 'bridge', 'pegkeeper', 'premint')) as is_circulating_from,
   ```

   (Naming detail: per-side flags `is_circulating_from` + `is_circulating_to`, OR a single `is_circulating` if the predicate is symmetric. Operator picks final shape during implementation.)

3. **Update parity cube SQL** to filter on `is_circulating` for supply / transfer_volume computations. Mirrors legacy's CASE-WHEN supply zeroing + transfer mint/burn tagging per Peter Lens 1 §2:

   ```diff
   -    sum(amount_usd_legacy) as transfer_volume_usd,
   +    sum(CASE WHEN is_circulating_from AND is_circulating_to THEN amount_usd_legacy ELSE 0 END) as transfer_volume_usd,
   ```

   Apply the BSC-USD1 hardcoded exemption per Peter §2 Consumer A (line 25-27 in legacy macro).

### Estimated diff

~9-12 LOC across 2-3 files per Samir Lens 4 estimate. Larger if the consumer-flag rename touches more downstream views than the 5 enriched-view sites; verify via grep before locking the PR.

### Reviewer routing

- Porter (dbt-logic correctness)
- Peter (legacy-archaeology sanity on the CASE-WHEN mirror)
- Bolton (semantic-layer review on the predicate consistency + flag rename)

### Sequencing

- **Phase 1:** lands AFTER the ETH seed PR (§E Phase 1) lands AND §C validation passes for ETH.
- **Phase 1a:** the same fold-in PR works for non-ETH chains once their seed rows land; no additional fold-in PR per chain. (Predicate is chain-agnostic; data does the per-chain work.)

---

## §G — VERIFICATION

Post-rollout, query `agg_comparison_chain_contract_date` for the chain. Confirm drift falls within tolerance.

### Tolerance per metric

Per [`../../contracts/validation_thresholds.yml`](../../contracts/validation_thresholds.yml) (post-#4547 + #4561):

| Metric | Tolerance band |
|---|---|
| `stablecoin_transfer_volume_all` | cent-perfect (warn 0.001 / fail 0.005) |
| `stablecoin_transfer_volume_p2p` | cent-perfect (warn 0.001 / fail 0.005) |
| `stablecoin_supply` | cent-perfect (warn 0.0005 / fail 0.0025) |
| `stablecoin_dau` | ±5% (warn 0.01 / fail 0.03) — substrate floor per Joanna v2 |
| `stablecoin_tokenholder_count` | ±15% (warn 0.10 / fail 0.30) — pending Phase 2 |

### Validation query (read-only Snowflake)

For each (chain, contract, metric) tuple, query `CORE.QUALITY_HUB.AGG_COMPARISON_CHAIN_CONTRACT_DATE` post-merge:

```sql
SELECT block_date, contract_address, metric,
       legacy_value, nextgen_value,
       (nextgen_value - legacy_value) / NULLIF(legacy_value, 0) AS rel_diff,
       status_lg_nx
FROM CORE.QUALITY_HUB.AGG_COMPARISON_CHAIN_CONTRACT_DATE
WHERE chain = '<chain>'
  AND block_date >= DATEADD('day', -30, current_date)
  AND metric IN ('stablecoin_transfer_volume_all', 'stablecoin_supply', 'stablecoin_dau', 'stablecoin_tokenholder_count')
ORDER BY block_date DESC, contract_address, metric;
```

### Pass criteria

- 95%+ of (block_date, contract, metric) rows pass at warn threshold.
- 99%+ pass at fail threshold.
- Drift sign is two-sided (legacy and nextgen disagree both ways) — structural one-sided drift (always parity > legacy or always parity < legacy) is a red flag indicating residual semantic gap.

### Residual investigation

If drift remains after fold-in:

1. Per-contract drill-down — which contracts contribute most to remaining drift?
2. Per-day drill-down — is there a specific day with outsized drift?
3. Cross-reference Joanna Lens 3 §3 empirical patterns (e.g., bridge-heavy days, LLAMMA controller batches).
4. Check whether legacy has additional dim tables not yet mirrored (e.g., `fact_<chain>_stablecoin_burn_addresses`, `fact_<chain>_stablecoin_excluded_addresses`).
5. Escalate to cross-fleet sync if root cause is non-obvious.

---

## §H — Per-chain rollout checklist (copyable)

For each chain in Phase 1 + Phase 1a, copy this checklist into the seed PR description + work through it sequentially:

```markdown
## <chain> parity rollout checklist

### §A — Source of truth mapping
- [ ] Identify legacy premint dim row count: ___
- [ ] Identify legacy bridge dim row count: ___
- [ ] Map each row group to nextgen contract_type + subtype per §A mapping table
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
- [ ] Legacy premint count = nextgen treasury+pegkeeper count: ___ / ___ ✓ or ✗
- [ ] Legacy bridge count = nextgen bridge count: ___ / ___ ✓ or ✗
- [ ] Known asymmetries documented in PR description

### §F — Parity cube fold-in (Phase 1 only; subsequent chains use the existing fold-in)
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
- [ ] Drift sign is two-sided (no structural one-direction drift)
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
- [`nextgen_architecture/option_x_recommendation.md`](nextgen_architecture/option_x_recommendation.md) — Bolton Option X Part 2 (consumer predicate extension) operationalized here.
- [`nextgen_architecture/cross_vm_filter_inconsistency.md`](nextgen_architecture/cross_vm_filter_inconsistency.md) — 5 EVM consumer-predicate sites enumerated.
- [`legacy_methodology/`](legacy_methodology/) — Peter Lens 1 fold-in (PLACEHOLDER) — supply-zeroing + transfer-tagging legacy SQL refs for the CASE-WHEN mirror.
- [`cross_chain_anchor/`](cross_chain_anchor/) — Joanna Lens 3 fold-in (PLACEHOLDER) — empirical drift correlation + chain inventory.
- [`dim_tables_by_chain/`](dim_tables_by_chain/) — per-chain legacy dim references (PLACEHOLDER, mostly).
- [`../../models/dimensions/protocol_contracts/README.md`](../../models/dimensions/protocol_contracts/README.md) §"Treasury/Bridge/Pegkeeper Umbrella for Parity Logic" — the canonical schema documentation for the umbrella pattern (updated this PR).
- [`../../contracts/validation_thresholds.yml`](../../contracts/validation_thresholds.yml) — tolerance bands for §G verification.

Source: Chris tg 3554 (steps surfaced) + tg 3556 (4-fork ratify) + Peter Lens 1 + Bolton Lens 2 + Joanna Lens 3 + Samir Lens 4 diff estimate.
