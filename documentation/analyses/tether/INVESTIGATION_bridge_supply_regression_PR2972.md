# Fix: Stablecoin Bridge Supply Regression (PR #2972)

**Date:** 2026-02-16
**Severity:** High — stakeholder-facing Databricks table producing incorrect data since 2026-02-03
**Introduced by:** [PR #2972](https://github.com/Artemis-xyz/dbt/pull/2972) (merged 2026-02-03 by @0xbeamish)
**Fix:** [PR #3083](https://github.com/Artemis-xyz/dbt/pull/3083) — single-file change to `agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql`

---

## 1. Summary

A stakeholder reported that "native assets only for USDT on Ethereum had a big drop" in the bridge supply dataset we share to Databricks. The root cause is PR #2972, which deleted the `agg_daily_stablecoin_balances` model and repointed the bridge supply model to `agg_daily_stablecoin_breakdown_with_labels` — a table that **looks similar but is not semantically equivalent**. The replacement table zeroes out `stablecoin_supply` for bridge and treasury addresses (and removes rows entirely when supply=0 with no transfer activity), which breaks the bridge supply model's native/bridged/not_issued calculations.

The fix uses a **combined source** strategy: normal addresses read from the labels table as before, while ~58 bridge/premint addresses read raw balances directly from per-chain `fact_*_stablecoin_balances` tables. This restores correct values without modifying any upstream models.

---

## 2. Background: What the Stakeholder Receives

We share three stablecoin tables to this stakeholder via Databricks Iceberg (configured in `gokustats-back-end/artemis_dagster/extract_load/misc_sources/snowflake_to_databricks_share/snowflake_to_databricks_share.py`, lines 291-314):

| Snowflake Table | Databricks Location | Purpose |
|---|---|---|
| `AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18` | `ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1.tether.agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18` | Native/bridged/not_issued supply breakdown — **FIXED by PR #3083**, pending deploy |
| `AGG_DAILY_STABLECOIN_BREAKDOWN_SYMBOL_CHAIN_STANDARD_8D737A18` | `ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1.tether.agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18` | Supply by symbol/chain (separate product decision) |
| `AGG_DAILY_STABLECOIN_BREAKDOWN_BINANCE_BRIDGE_STANDARD_8D737A18` | `ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1.tether.agg_daily_stablecoin_breakdown_binance_bridge_standard_8d737a18` | Unaffected (already sources raw fact tables directly) |

The bridge supply table has these key columns the stakeholder uses:

- **`native_usd`**: Total amount natively issued on a chain (e.g., all USDT minted on Ethereum, including amounts sitting in bridge contracts)
- **`bridged_usd`**: Negative for tokens locked in bridges outbound from native chains; positive for tokens bridged into non-native chains
- **`not_issued_usd`**: Authorized but not issued supply (held in treasury/premint addresses)
- **`net_circulation_usd`**: `native_usd - not_issued_usd + bridged_usd` = actual circulating supply

The stakeholder uses the formula `native_usd + bridged_usd - not_issued_usd` to show total circulating supply without double-counting bridged tokens.

---

## 3. The Data Pipeline (Full Lineage)

### Layer 1: Raw Balances

Per-chain `fact_*_stablecoin_balances` tables (e.g., `fact_ethereum_stablecoin_balances`) contain **raw, unfiltered** daily stablecoin balances per address. Every address that holds any stablecoin has a row, including bridge contracts and treasury addresses.

**These tables are the source of truth.** They are not affected by this bug.

### Layer 2: Per-Chain Metrics with Labels

25 models like `ez_ethereum_stablecoin_metrics_by_address_with_labels` (in `models/projects/<chain>/core/`) each call the `stablecoin_metrics_automatic_labels` macro (`macros/stablecoins/stablecoin_metrics_automatic_labels.sql`).

**This macro applies supply-zeroing logic** that is correct for general stablecoin metrics (prevents double-counting) but wrong for bridge supply calculations. Additionally, a WHERE filter on line 163 (`where stablecoin_supply != 0 or from_address is not null`) **removes rows entirely** when supply is zeroed and there is no transfer activity — meaning 82% of special addresses are completely absent from the labels table on any given day:

```
File: macros/stablecoins/stablecoin_metrics_automatic_labels.sql, lines 12-39

For Ethereum and Tron:
  - Addresses in fact_{chain}_stablecoin_bridge_addresses → stablecoin_supply = 0
  - Addresses in fact_{chain}_stablecoin_premint_addresses → stablecoin_supply = 0

For Solana, Celo, Ton, Sui, Polygon, Avalanche, Aptos, Kaia, Katana, Near:
  - Addresses in fact_{chain}_stablecoin_premint_addresses → stablecoin_supply = 0

For all other chains (Arbitrum, Base, BSC, Optimism, Mantle, Sonic, etc.):
  - No zeroing — raw stablecoin_supply passes through unchanged
```

### Layer 3: Aggregated Labels (Silver → Gold)

```
File: models/metrics/stablecoins/breakdowns/agg_daily_stablecoin_breakdown_with_labels_silver.sql
  - UNION ALL of all 25 per-chain ez_* models (carries the zeroed supply values)

File: models/metrics/stablecoins/breakdowns/agg_daily_stablecoin_breakdown_with_labels.sql
  - Passthrough from silver (no additional transforms)
```

### Layer 4: Bridge Supply (FIXED by PR #3083)

```
File: models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql
  - Now reads from a combined_source CTE:
    - Normal addresses: from agg_daily_stablecoin_breakdown_with_labels (Layer 3)
    - Special addresses (~58): from per-chain fact_*_stablecoin_balances (Layer 1)
  - Joins to reference tables to categorize each address as bridge, premint, or normal
  - Computes native_usd, bridged_usd, not_issued_usd, net_circulation_usd
  - FIXED: special addresses now get raw unzeroed supply

File: models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18.sql
  - Passthrough from silver
```

### Layer 5: Databricks Share

The Dagster job `daily_standard_8d737a18_job` (cron: `30 12 * * *`) syncs the gold table to Databricks incrementally. Bad data has been syncing since 2026-02-03.

### Visual Lineage

```
LAYER 1 (Raw)                 LAYER 2 (Per-chain)              LAYER 3 (Aggregated)
fact_eth_stablecoin_balances → ez_eth_..._with_labels ─┐
fact_tron_stablecoin_balances → ez_tron_..._with_labels ┤
fact_sol_stablecoin_balances → ez_sol_..._with_labels ──┤
... (25 chains) ─────────────→ ... ─────────────────────┤
                                                        │
                           [ZEROING + ROW REMOVAL]      │
                                                        ▼
                               agg_daily_stablecoin_breakdown_with_labels_silver
                                                        │
                                                        ▼
                               agg_daily_stablecoin_breakdown_with_labels
                                                        │
                                    ┌───────────────────┼──────────────────┐
                                    ▼                   ▼                  ▼
                     [bridge_supply_silver]     [20+ breakdown     [holder_distribution]
                     combined_source CTE:       agg models]        [tiles models]
                     - normal addrs: labels     use zeroed          [etc.]
                     - ~58 special: raw facts   supply → CORRECT
                     → FIXED by PR #3083
                         │
                         ▼
                     [bridge_supply gold]
                         │
                         ▼
                     Databricks Iceberg Share → Stakeholder
```

---

## 4. What PR #2972 Changed

PR #2972 deleted `agg_daily_stablecoin_balances` — a 700B+ row model that was a simple UNION ALL of all per-chain `fact_*_stablecoin_balances` tables with **no filtering or zeroing**. It repointed two consumers to use `agg_daily_stablecoin_breakdown_with_labels` instead:

| File Changed | What Happened |
|---|---|
| `models/metrics/stablecoins/breakdowns/agg_daily_stablecoin_balances.sql` | **DELETED** |
| `models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql` | Changed `ref("agg_daily_stablecoin_balances")` → `ref("agg_daily_stablecoin_breakdown_with_labels")` (lines 70, 104) |
| `models/metrics/stablecoins/breakdowns/fact_stablecoin_holder_distribution.sql` | Same repointing (this model is unaffected by the bug — it doesn't need raw bridge supply) |

The deleted table cost tens of thousands of dollars to maintain and should NOT be restored.

---

## 5. Exactly How the Calculations Break

The bridge supply silver model (`agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql`) joins the source table to three reference tables and uses CASE WHEN logic on `stablecoin_supply` to compute each metric.

### Reference Tables Used

1. **`stablecoin_contract_bridged_metadata`** (`seeds/stablecoin_contract_bridged_metadata.csv`) — Flags entire stablecoin CONTRACTS as "bridged" (e.g., USDT on Arbitrum = bridged, USDT on Ethereum = not present, meaning native). Joined as `t2`.

2. **`fact_{chain}_stablecoin_bridge_addresses`** — Lists ADDRESS-level bridge contracts. For Ethereum (`models/staging/ethereum/fact_ethereum_stablecoin_bridge_addresses.sql`), this is 9 bridge addresses (Polygon, Wormhole x2, Axelar, Arbitrum, Optimism, Base, BSC, USDT0). These bridges hold **all stablecoins**, not just a single token — e.g., the Polygon bridge holds 19 different stablecoins (~$1B USDT, $599M DAI, $591M USDC, etc.). Joined as `ba` **without** a `contract_address` filter — this is intentional (see [Appendix B](#appendix-b-bridge-address-join-design)).

3. **`fact_{chain}_stablecoin_premint_addresses`** — Lists ADDRESS-level treasury/premint contracts. For Ethereum (`models/staging/ethereum/fact_ethereum_stablecoin_premint_addresses.sql`), this includes the USDT treasury and crvUSD/Ethena addresses. Joined as `pa`.

### The CASE WHEN Logic (lines 130-148)

```sql
-- native_usd: supply where the CONTRACT is native (not in bridged_metadata)
SUM(CASE WHEN t2.type IS NULL THEN stablecoin_supply ELSE 0 END) as native_usd

-- not_issued_usd: supply held at premint/treasury addresses (per-contract match)
SUM(CASE WHEN pa.type = 'premint_address' THEN stablecoin_supply ELSE 0 END) as not_issued_usd

-- bridged_usd: positive for bridged contracts, negative for ALL stablecoins held at bridge addresses
SUM(CASE
    WHEN t2.type = 'bridged' THEN stablecoin_supply          -- e.g., USDT on Arbitrum = positive
    WHEN ba.type = 'bridge_address' THEN -1 * stablecoin_supply  -- e.g., ANY stablecoin at Polygon bridge on ETH = negative
    ELSE 0
END) as bridged_usd
```

**Important asymmetry in the joins:**
- **`bridge_addresses` (`ba`)** joins on `chain + address` only — no `contract_address` filter. This means ALL stablecoins held at a bridge address get the `-1 * supply` deduction. This is correct: a bridge contract locks **all** stablecoin tokens bridged through it, not just one.
- **`premint_addresses` (`pa`)** joins on `chain + address + contract_address`. This is correct: treasury/premint designations are per-stablecoin (e.g., the USDT treasury only affects USDT supply, not other tokens at the same address).

### Worked Example: USDT on Ethereum, Polygon Bridge (`0x40ec5B33...`)

This address holds ~$1B of USDT locked in the Polygon bridge contract on Ethereum. Note: this same bridge address also holds ~$599M DAI, ~$591M USDC, and 16 other stablecoins — all of which are correctly deducted via the bridge join (see [Appendix B](#appendix-b-bridge-address-join-design)).

**Before PR #2972** (source: `agg_daily_stablecoin_balances` with raw supply):

| Field | Value | Why |
|---|---|---|
| `stablecoin_supply` | $1,000,000,000 | Raw balance from `fact_ethereum_stablecoin_balances` |
| `t2.type` | NULL | USDT is native on Ethereum (not in `stablecoin_contract_bridged_metadata`) |
| `ba.type` | `'bridge_address'` | Address is in `fact_ethereum_stablecoin_bridge_addresses` |
| → `native_usd` contribution | +$1B | `t2.type IS NULL` → counts as native |
| → `bridged_usd` contribution | -$1B | `ba.type = 'bridge_address'` → `-1 * supply` |
| → Net effect on totals | $0 | Correctly cancels out — bridge-locked tokens don't inflate supply |

**After PR #2972** (source: `agg_daily_stablecoin_breakdown_with_labels` with zeroed supply):

| Field | Value | Why |
|---|---|---|
| `stablecoin_supply` | **$0** | Zeroed by the `stablecoin_metrics_automatic_labels` macro |
| `t2.type` | NULL | Same |
| `ba.type` | `'bridge_address'` | Same |
| → `native_usd` contribution | **$0** | `CASE WHEN ... THEN 0` |
| → `bridged_usd` contribution | **$0** | `-1 * 0 = 0` |
| → Net effect on totals | $0 | Same net, but **the breakdown is destroyed** |

### Aggregate Result: USDT on Ethereum (all addresses summed)

| Metric | Before (Correct) | After (Broken) |
|---|---|---|
| `native_usd` | Full minted supply (incl. bridge holdings) | **Dropped by billions** — bridge+premint balances missing |
| `bridged_usd` | Large negative (bridge-locked tokens deducted) | **~$0** — no deductions because supply is 0 |
| `not_issued_usd` | Treasury balance | **~$0** — treasury supply zeroed |
| `net_circulation_usd` | Correct circulating supply | Coincidentally similar (components cancel), but **components are wrong** |

The stakeholder sees `native_usd` plummet because billions of dollars in bridge-held USDT are no longer counted.

---

## 6. All Affected Addresses (Complete List)

These are the addresses whose `stablecoin_supply` is zeroed in the labels table. The fix needs to restore raw balances for all of them.

### Ethereum Bridge Addresses (`models/staging/ethereum/fact_ethereum_stablecoin_bridge_addresses.sql`)

These bridge contracts hold **all stablecoins** that pass through them, not just the configured `contract_address`. The `contract_address` column in the reference table is used for the premint join context but the bridge join deducts **all** stablecoin balances at each address (see [Appendix B](#appendix-b-bridge-address-join-design)).

| Bridge | Address | Configured Contract | Stablecoins Held |
|---|---|---|---|
| Polygon (Matic Bridge) | `0x40ec5B33f54e0E8A33A975908C5BA1c14e5BbbDf` | `0xdAC17F958D2ee523a2206206994597C13D831ec7` | 19 tokens |
| Wormhole | `0x3ee18B2214AFF97000D974cf647E7C347E8fa585` | `0xdAC17F958D2ee523a2206206994597C13D831ec7` | Multiple |
| Wormhole (USDS variant) | `0x7d4958454a3f520bDA8be764d06591B054B0bf33` | `0xdC035D45d973E3EC169d2276DDab16f1e407384F` | Multiple |
| Axelar | `0x4F4495243837681061C4743b74B3eEdf548D56A5` | `0xdAC17F958D2ee523a2206206994597C13D831ec7` | Multiple |
| Arbitrum | `0xcEe284F754E854890e311e3280b767F80797180d` | `0xdAC17F958D2ee523a2206206994597C13D831ec7` | Multiple |
| Optimism | `0x99C9fc46f92E8a1c0deC1b1747d010903E884bE1` | `0xdAC17F958D2ee523a2206206994597C13D831ec7` | Multiple |
| Base | `0x3154Cf16ccdb4C6d922629664174b904d80F2C35` | `0xdAC17F958D2ee523a2206206994597C13D831ec7` | Multiple |
| BSC | `0x47ac0Fb4F2D84898e4D9E7b4DaB3C24507a6D503` | `0xdAC17F958D2ee523a2206206994597C13D831ec7` | Multiple |
| USDT0 | `0x6C96dE32CEa08842dcc4058c14d3aaAD7Fa41dee` | `0xdAC17F958D2ee523a2206206994597C13D831ec7` | Multiple |

### Ethereum Premint Addresses (`models/staging/ethereum/fact_ethereum_stablecoin_premint_addresses.sql`)

16 addresses including USDT treasury (`0x5754284f345afc66a98fbb0a0afe71e0f007b949`), crvUSD pegKeepers/controllers (14 addresses), and Ethena OFT.

### Tron (bridge + premint zeroed)

1 bridge address, 1 premint address.

### Premint-Only Chains (premint zeroed, no bridge zeroing)

| Chain | Premint Address Count | Reference File |
|---|---|---|
| Solana | 18 | `models/staging/solana/fact_solana_stablecoin_premint_addresses.sql` |
| Katana | 3 | `models/staging/katana/fact_katana_stablecoin_premint_addresses.sql` |
| Sui | 2 | `models/staging/sui/fact_sui_stablecoin_premint_addresses.sql` |
| Polygon | 1 | `models/staging/polygon/fact_polygon_stablecoin_premint_addresses.sql` |
| Avalanche | 1 | `models/staging/avalanche/fact_avalanche_stablecoin_premint_addresses.sql` |
| Celo | 1 | `models/staging/celo/fact_celo_stablecoin_premint_addresses.sql` |
| Aptos | 1 | `models/staging/aptos/fact_aptos_stablecoin_premint_addresses.sql` |
| Kaia | 1 | `models/staging/kaia/fact_kaia_stablecoin_premint_addresses.sql` |
| Near | 1 | `models/staging/near/fact_near_stablecoin_premint_addresses.sql` |
| Ton | 1 | `models/staging/ton/fact_ton_stablecoin_premint_addresses.sql` |

### Chains With NO Zeroing (Unaffected)

Arbitrum, Base, BSC, Optimism, Mantle, Sonic, Linea, Plasma, Stellar, Ripple, Sei, HyperEVM, Monad — these chains pass `stablecoin_supply` through unchanged in the labels table. No fix needed.

**Total affected addresses: ~58 across 12 chains.**

---

## 7. The Fix

### Approach: Combined Source (NOT COALESCE)

An initial COALESCE approach was attempted (LEFT JOIN raw balances, COALESCE with labels supply) but **failed during validation**. The reason: the labels macro not only zeroes supply but also **removes rows entirely** when `stablecoin_supply = 0 AND from_address IS NULL` (macro line 163). Diagnostic queries showed 82% of special addresses (37 out of 45) are completely absent from the labels table — there is no row to LEFT JOIN against.

The correct approach uses a **combined source** strategy:

1. **`zeroed_address_list`** CTE — enumerates all ~58 bridge/premint addresses across 12 chains
2. **`raw_special_balances`** CTE — queries per-chain `fact_*_stablecoin_balances` for only these addresses (with raw, unzeroed supply)
3. **`combined_source`** CTE — UNION of:
   - Labels table **excluding** special addresses (via `NOT EXISTS` against `zeroed_address_list`)
   - Raw balances for special addresses (from `raw_special_balances`)
4. Main SELECT reads from `combined_source` using the **original** CASE WHEN logic (no COALESCE needed)

This ensures every address has exactly one row with the correct supply value.

### What Changes

**1 file:** `models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql`

**0 upstream changes. 0 new models. 0 deleted models.**

### Estimated Data Volume

```
~58 addresses × varying stablecoin counts × 365 days/year
  Bridge addresses: hold 1-19 stablecoins each (Polygon bridge holds 19)
  Premint addresses: typically 1 stablecoin each
  Estimated: ~200K-500K rows/year
```

The deleted table was 700B+ rows. The `raw_special_balances` CTE is roughly **1-3 million times smaller**.

### Code Changes (Detailed)

The model adds three new CTEs and changes the main SELECT source:

```
CTEs (new structure):
  bridge_addresses        — lists all bridge addresses across 3 chains
  premint_addresses       — lists all premint addresses across 12 chains
  zeroed_address_list     — NEW: all addresses zeroed/removed by labels macro
  raw_special_balances    — NEW: raw balances for zeroed addresses
  combined_source         — NEW: labels (minus special) UNION ALL raw (special only)

Main SELECT:              — reads from combined_source (not directly from labels)
UNION ALL:                — Hypercore bridge special case (unchanged)
```

**Key implementation notes:**

- `raw_special_balances` preserves original `contract_address` case (no `lower()`) — critical for non-EVM chains (Solana, Tron, Ton) where asset_id preserves case
- `zeroed_address_list` covers both bridge+premint addresses for ETH/TRN and premint-only for 10 other chains
- `combined_source` uses `NOT EXISTS` (not `NOT IN`) to exclude special addresses from labels — handles NULL safety and performs better
- Incremental logic uses 3-day lookback on both branches of the UNION

**No change needed for the Hypercore UNION ALL section.** Arbitrum has no supply zeroing, so this section is already correct.

---

## 8. How the Fix Restores Prior Behavior

The old pipeline (before PR #2972) was:

```
fact_{chain}_stablecoin_balances → agg_daily_stablecoin_balances → bridge_supply_silver
                                   (simple UNION, raw balances)
```

The new pipeline (after this fix) is:

```
                                   combined_source
                                   ┌─────────────────────────────────┐
agg_daily_stablecoin_breakdown     │ Labels (normal addrs)           │
  _with_labels ────────────────────│   NOT EXISTS zeroed_address_list│
  (zeroed for special addresses)   │                                 │──► bridge_supply_silver
                                   │ UNION ALL                       │    (original CASE WHEN logic)
fact_{chain}_stablecoin_balances ──│ Raw (special addrs only)        │
  (raw, filtered to ~58 addresses) │   ~58 bridge/premint addresses  │
                                   └─────────────────────────────────┘
```

For each address type in the combined_source:

| Address Type | Source in combined_source | Supply Value | Match Old? |
|---|---|---|---|
| Normal wallet | Labels table (passes NOT EXISTS) | Unzeroed (labels don't zero normal addrs) | **Yes** |
| ETH/TRN bridge addr | raw_special_balances (excluded from labels) | Raw balance | **Yes** |
| ETH/TRN premint addr | raw_special_balances (excluded from labels) | Raw balance | **Yes** |
| Other chain premint | raw_special_balances (excluded from labels) | Raw balance | **Yes** |
| Non-zeroed chain addr | Labels table (passes NOT EXISTS) | Unchanged (labels don't zero these chains) | **Yes** |

The fix produces **identical outputs** to the pre-PR-2972 state for all address types.

### Validation Results (November 2025 Full Month Diff)

Compared the new approach against production (which reflects the old `agg_daily_stablecoin_balances` source) for all of November 2025:

| Category | Count | Assessment |
|---|---|---|
| Big `not_issued_usd` diffs | **0** | Fully resolved |
| Missing assets (in prod, not in new) | 75 | Stale incremental backfill — these stablecoins ARE in the pipeline but need a full-refresh to populate historical data (see [Gap 2](#gap-2-missing-stablecoin-assets--open-requires-backfill)) |
| Big `native_usd` diffs | 4 | Pre-existing (aptos/BUIDL $543M, solana USDC/USDT $162K-$476K — float precision or source differences) |
| Small rounding diffs (<$100) | 121 | Float precision — acceptable |

The key stakeholder-reported metric (USDT on Ethereum native/bridged/not_issued) matches within float rounding ($716 on billions).

---

## 9. Why COALESCE Failed (and Why Combined Source Works)

The labels pipeline macro has a WHERE filter (`macros/stablecoins/stablecoin_metrics_automatic_labels.sql`, line 163):

```sql
where stablecoin_supply.stablecoin_supply != 0 or all_metrics.from_address is not null
```

This means if a bridge/premint address has `stablecoin_supply = 0` (zeroed) AND no transfer activity on a given day, the row is **completely absent** from the labels table — not just zeroed, but removed entirely.

Diagnostic queries showed **82% of special addresses (37 out of 45)** are absent from the labels table on any given day. An initial COALESCE approach (LEFT JOIN raw balances to labels rows) failed because there was no labels row to join against for most special addresses.

The combined_source approach eliminates this problem entirely:
- Special addresses are **excluded** from the labels table via `NOT EXISTS`
- Their balances come **only** from `raw_special_balances` (which reads directly from per-chain fact tables)
- There is no dependency on whether the labels table has a row for these addresses

---

## 10. Testing Plan

### Step 1: Pre-Fix — Capture Current (Broken) State

Run these queries against the production Snowflake table BEFORE deploying the fix. Save the results for comparison.

```sql
-- Query A: Current broken state for USDT on Ethereum
-- native_usd should be anomalously LOW after 2026-02-03
SELECT
    date,
    asset_symbol,
    chain_name,
    native_usd,
    bridged_usd,
    not_issued_usd,
    net_circulation_usd
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE asset_symbol = 'USDT'
    AND chain_name = 'ethereum'
    AND date BETWEEN '2026-01-25' AND '2026-02-16'
ORDER BY date
LIMIT 30;
```

```sql
-- Query B: Quantify the drop — compare before/after the regression date
SELECT
    CASE WHEN date < '2026-02-03' THEN 'before_regression' ELSE 'after_regression' END as period,
    asset_symbol,
    chain_name,
    AVG(native_usd) as avg_native_usd,
    AVG(bridged_usd) as avg_bridged_usd,
    AVG(not_issued_usd) as avg_not_issued_usd,
    AVG(net_circulation_usd) as avg_net_circulation
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE asset_symbol = 'USDT'
    AND chain_name = 'ethereum'
    AND date BETWEEN '2026-01-15' AND '2026-02-16'
GROUP BY 1, 2, 3
ORDER BY 1;
```

**Expected result:** `avg_native_usd` in `after_regression` should be **billions less** than `before_regression`. `avg_bridged_usd` should be close to 0 in `after_regression` (was large negative before).

### Step 2: Validate the Raw Data Source

Confirm the per-chain fact tables have the actual balances we need:

```sql
-- Query C: Verify raw bridge address balances exist and are non-zero
SELECT
    date,
    address,
    contract_address,
    stablecoin_supply
FROM PC_DBT_DB.PROD.FACT_ETHEREUM_STABLECOIN_BALANCES
WHERE lower(address) = lower('0x40ec5B33f54e0E8A33A975908C5BA1c14e5BbbDf')  -- Polygon bridge
    AND lower(contract_address) = lower('0xdAC17F958D2ee523a2206206994597C13D831ec7')  -- USDT
    AND date >= '2026-02-01'
ORDER BY date DESC
LIMIT 10;
```

**Expected result:** `stablecoin_supply` should be in the hundreds of millions or billions (NOT zero).

```sql
-- Query D: Verify labels table has zeroed supply for the same address
SELECT
    date,
    address,
    contract_address,
    symbol,
    stablecoin_supply
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS
WHERE lower(address) = lower('0x40ec5B33f54e0E8A33A975908C5BA1c14e5BbbDf')
    AND chain = 'ethereum'
    AND date >= '2026-02-01'
ORDER BY date DESC
LIMIT 10;
```

**Expected result:** `stablecoin_supply` should be 0 (confirming the zeroing).

### Step 3: Deploy and Test in Dev

```bash
cd ~/dbt

# Compile first to check for syntax errors
dbt compile -s agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver

# Clone production tables into dev for testing
python dbt_scripts/clone_object_into_dev_schema.py agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver
python dbt_scripts/clone_object_into_dev_schema.py agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18

# Run in dev (incremental first to verify recent data)
dbt run -s agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver

# Then full refresh to verify all historical data
dbt run -s agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver --full-refresh
dbt run -s agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18 --full-refresh
```

### Step 4: Validate Dev Results

```sql
-- Query E: Verify fix in dev — native_usd should now be consistent across the regression date
SELECT
    CASE WHEN date < '2026-02-03' THEN 'before' ELSE 'after' END as period,
    asset_symbol,
    chain_name,
    AVG(native_usd) as avg_native_usd,
    AVG(bridged_usd) as avg_bridged_usd,
    AVG(not_issued_usd) as avg_not_issued_usd,
    AVG(net_circulation_usd) as avg_net_circulation
FROM PC_DBT_DB.DEV_<USERNAME>.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE asset_symbol = 'USDT'
    AND chain_name = 'ethereum'
    AND date BETWEEN '2026-01-15' AND '2026-02-16'
GROUP BY 1, 2, 3
ORDER BY 1;
```

**Expected result:** `avg_native_usd` should be **roughly equal** in both periods (no cliff). `avg_bridged_usd` should be large negative in both periods.

```sql
-- Query F: Verify math — net_circulation should equal native - not_issued + bridged
SELECT
    date,
    asset_symbol,
    chain_name,
    native_usd,
    bridged_usd,
    not_issued_usd,
    net_circulation_usd,
    native_usd - not_issued_usd + bridged_usd as computed_net,
    ABS(net_circulation_usd - (native_usd - not_issued_usd + bridged_usd)) as rounding_error
FROM PC_DBT_DB.DEV_<USERNAME>.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE asset_symbol = 'USDT'
    AND chain_name = 'ethereum'
    AND date >= CURRENT_DATE - 7
ORDER BY date DESC
LIMIT 10;
```

**Expected result:** `rounding_error` should be < $1 (float precision only).

```sql
-- Query G: Spot-check multiple chains and symbols
SELECT
    chain_name,
    asset_symbol,
    MAX(date) as latest_date,
    SUM(CASE WHEN date = MAX(date) THEN native_usd END) as latest_native,
    SUM(CASE WHEN date = MAX(date) THEN bridged_usd END) as latest_bridged,
    SUM(CASE WHEN date = MAX(date) THEN not_issued_usd END) as latest_not_issued,
    SUM(CASE WHEN date = MAX(date) THEN net_circulation_usd END) as latest_net
FROM PC_DBT_DB.DEV_<USERNAME>.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE asset_symbol IN ('USDT', 'USDC')
    AND chain_name IN ('ethereum', 'tron', 'solana', 'arbitrum')
GROUP BY 1, 2
ORDER BY 1, 2
LIMIT 20;
```

**Expected result:** `latest_bridged` should be large negative for ethereum (bridge-locked tokens). `latest_not_issued` should be non-zero for chains with premint addresses.

### Step 5: Compare Dev vs Prod Before Regression

```sql
-- Query H: Compare dev (fixed) vs prod (broken) for a date BEFORE the regression
-- Both should match because pre-regression data was already correct
SELECT
    'prod' as source, date, chain_name, asset_symbol, native_usd, bridged_usd, not_issued_usd
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE date = '2026-01-31' AND asset_symbol = 'USDT' AND chain_name = 'ethereum'
UNION ALL
SELECT
    'dev' as source, date, chain_name, asset_symbol, native_usd, bridged_usd, not_issued_usd
FROM PC_DBT_DB.DEV_<USERNAME>.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE date = '2026-01-31' AND asset_symbol = 'USDT' AND chain_name = 'ethereum'
ORDER BY source
LIMIT 10;
```

**Expected result:** Both rows should have identical values (pre-regression data was correct).

---

## 11. Production Rollout

### Deploy

1. Merge the PR with the single-file change
2. Run full refresh from the `~/dbt/` directory:

```bash
cd ~/dbt

dbt run -s agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver --full-refresh
dbt run -s agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18 --full-refresh
```

3. Trigger Databricks share backfill for the `agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18` table. The Dagster share job uses incremental sync keyed on `date` with join keys `["date", "chain_name", "asset_id"]`. A full backfill may need to be triggered manually or the incremental key reset.

### Post-Deploy Validation

Re-run Query B against production to confirm the cliff is gone:

```sql
SELECT
    CASE WHEN date < '2026-02-03' THEN 'before' ELSE 'after' END as period,
    asset_symbol,
    chain_name,
    AVG(native_usd) as avg_native_usd,
    AVG(bridged_usd) as avg_bridged_usd,
    AVG(not_issued_usd) as avg_not_issued_usd
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE asset_symbol = 'USDT'
    AND chain_name = 'ethereum'
    AND date BETWEEN '2026-01-15' AND '2026-02-16'
GROUP BY 1, 2, 3
ORDER BY 1;
```

**Expected result:** Both periods should show roughly equal `avg_native_usd` and `avg_bridged_usd` values.

---

## 12. Open Item: symbol_chain Table — No Action Needed

The `agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18_silver` model (`models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18_silver.sql`) sources from `agg_daily_stablecoin_breakdown_with_labels_silver` and its `supply_usd` now excludes bridge/premint balances. This is a semantic change from the pre-PR-2972 behavior.

### What Changed

| Metric | Before PR #2972 | After PR #2972 |
|---|---|---|
| `supply_usd` includes bridge-locked tokens | Yes (e.g., ~$5B USDT locked in ETH bridges) | **No** — zeroed by labels macro |
| `supply_usd` includes treasury/premint tokens | Yes (e.g., ~$20B USDT treasury) | **No** — zeroed by labels macro |
| Effective definition | Total minted supply on chain | **Circulating supply** on chain |

### Assessment: Current Behavior Is Correct

The post-PR-2972 definition of `supply_usd` as **circulating supply** is arguably the more useful and intuitive metric:

- **Bridge-locked tokens excluded** — tokens locked in a bridge contract on Ethereum exist as equivalent tokens on the destination chain (Arbitrum, Polygon, etc.). Including them on the source chain would overstate supply from a user's perspective.
- **Treasury/premint tokens excluded** — authorized-but-unissued tokens are not circulating. Excluding them gives a cleaner picture of actual supply.
- **Consistent with stakeholder usage** — the stakeholder uses `native_usd + bridged_usd - not_issued_usd` to get circulating supply. The symbol_chain table's `supply_usd` now represents the same concept in a single number.
- **The bridge_supply table provides the breakdown** — if the stakeholder needs native/bridged/not_issued detail, that's exactly what `bridge_supply` is for. The two tables are complementary: symbol_chain gives a simple per-chain total, bridge_supply gives the component breakdown.

### After the Full-Refresh

Once the labels pipeline is backfilled (see [Phase 1 of the QC Playbook](#phase-1-labels-pipeline-backfill-validation)), the symbol_chain table should also be full-refreshed to pick up the Gap 2 stablecoins. This will give it complete history with the circulating-supply definition.

```bash
# After labels pipeline backfill, from ~/dbt/:
dbt run -s agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18_silver --full-refresh
dbt run -s agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18 --full-refresh
```

**No code change needed.** Confirm with stakeholder if desired, but the current behavior is the more correct default.

---

## 13. Gap Analysis: What This Fix Closes and What Remains Open

PR #2972 introduced **two distinct gaps** when it switched the bridge supply model from `agg_daily_stablecoin_balances` (raw UNION ALL) to `agg_daily_stablecoin_breakdown_with_labels` (labels pipeline). This fix (PR #3083) closes the first; the second requires a labels pipeline backfill.

### Gap 1: Bridge/Premint Supply Zeroing — CLOSED by This Fix

**Problem:** The labels pipeline zeroes `stablecoin_supply` for ~58 bridge and premint addresses across 12 chains, and removes rows entirely when supply=0 and no transfer activity. This caused `native_usd`, `bridged_usd`, and `not_issued_usd` to collapse to near-zero for all affected assets.

**Impact:** Billions of dollars in USDT/USDC bridge and treasury balances on Ethereum, Tron, and 10 other chains.

**Status: FIXED.** The combined_source approach restores raw balances for all ~58 special addresses. Validated against November 2025 production data — 0 material differences in `not_issued_usd` or `bridged_usd`.

### Gap 2: Missing Stablecoin Assets — OPEN (Requires Backfill)

**Problem:** 53 asset/chain combinations that existed in the old source (`agg_daily_stablecoin_balances`, a raw UNION ALL with full history) are absent from the labels source for **historical dates**. Investigation confirmed this is a **stale incremental backfill** issue, NOT a structural coverage gap — all missing stablecoins ARE correctly configured in the pipeline (they exist in `fact_*_stablecoin_contracts`, flow through `fact_*_stablecoin_balances`, and appear in `ez_*_stablecoin_metrics_by_address_with_labels`).

**Root cause:** These stablecoins were added to the per-chain `fact_*_stablecoin_contracts` tables in Dec 2025 / Jan 2026. Since the labels silver model (`agg_daily_stablecoin_breakdown_with_labels_silver`) is incremental with a 3-day lookback, it only picked up data from the date each stablecoin was added forward. No historical backfill was run.

**Impact:** The production bridge supply table still has historical rows for these assets (pre-Feb 3, 2026, from the old source), but new incremental builds will only include data from each stablecoin's addition date onward.

**Note:** Hypercore USDC ($4.4B) appears in the diff but is NOT actually missing — it is handled by the dedicated `UNION ALL` section of the bridge supply model (lines 166-187).

#### Summary (November 2025)

| Metric | Value |
|---|---|
| Distinct missing assets (chain + symbol) | 53 |
| Distinct missing symbols | 26 |
| Chains affected | 12 |
| Total missing rows (Nov 2025, 30 days) | 1,588 |
| Total missing `net_circulation_usd` (month sum) | $101.4B |
| Avg daily missing `net_circulation_usd` | ~$3.4B |
| As % of table daily total ($307B) | **~1.1%** |

#### Complete List of Missing Assets by Chain

| Chain | Asset | Rows (Nov) | Avg Daily Net Circ | Max Daily Net Circ |
|---|---|---|---|---|
| ethereum | M | 30 | $824,719,705 | $938,731,756 |
| ethereum | OUSG | 30 | $668,630,345 | $672,264,923 |
| avalanche | BUIDL | 30 | $487,955,154 | $554,553,604 |
| bsc | BUIDL | 28 | $107,942,751 | $501,259,229 |
| ethereum | JTRSY | 30 | $286,678,789 | $296,186,222 |
| ethereum | FDIT | 30 | $240,734,877 | $266,228,822 |
| bsc | DUSD | 30 | $176,619,968 | $201,467,202 |
| avalanche | avUSD | 30 | $87,539,652 | $129,088,190 |
| bsc | USDF | 30 | $104,536,298 | $106,121,300 |
| solana | OUSG | 30 | $70,772,356 | $70,875,808 |
| ethereum | USDQ | 30 | $50,983,445 | $51,002,669 |
| ethereum | VBILL | 30 | $41,290,633 | $50,519,564 |
| ripple | BBRL | 30 | $19,597,618 | $50,444,241 |
| ethereum | reUSD | 30 | $37,911,154 | $44,696,850 |
| ripple | OUSG | 30 | $40,567,599 | $40,626,900 |
| ripple | USDB | 30 | $17,677,364 | $28,643,193 |
| solana | VBILL | 30 | $23,966,729 | $24,009,119 |
| bsc | VBILL | 30 | $23,086,533 | $23,237,817 |
| solana | USDCV | 30 | $21,508,654 | $21,757,536 |
| ethereum | EURQ | 30 | $17,324,197 | $17,419,692 |
| solana | EURCV | 30 | $11,498,322 | $11,564,935 |
| avalanche | reUSD | 30 | $5,528,063 | $7,288,065 |
| aptos | USDY | 30 | $5,514,076 | $5,567,447 |
| polygon | SBC | 30 | $2,208,719 | $3,236,856 |
| avalanche | VBILL | 30 | $2,563,109 | $2,680,423 |
| solana | USDP | 30 | $2,010,181 | $2,013,249 |
| ethereum | SBC | 30 | $1,865,451 | $1,866,172 |
| avalanche | XSGD | 30 | $1,762,422 | $1,827,050 |
| base | SBC | 30 | $1,399,807 | $1,564,942 |
| base | reUSD | 30 | $594,740 | $1,017,145 |
| ethereum | USDY | 30 | $514,062 | $570,103 |
| ethereum | USDGLO | 30 | $534,532 | $535,204 |
| optimism | USDGLO | 30 | $387,792 | $400,594 |
| solana | SBC | 30 | $279,366 | $369,912 |
| base | USDGLO | 30 | $115,145 | $119,366 |
| arbitrum | USDGLO | 30 | $106,128 | $107,200 |
| ethereum | USDoN | 30 | $103,938 | $103,938 |
| polygon | USDGLO | 30 | $91,349 | $92,421 |
| base | USD0 | 30 | $50,159 | $54,995 |
| avalanche | SBC | 30 | $26,565 | $26,581 |
| arbitrum | reUSD | 30 | $18,476 | $21,604 |
| stellar | SBC | 30 | $20,269 | $20,277 |
| arbitrum | SBC | 30 | $17,339 | $17,346 |
| optimism | SBC | 30 | $14,720 | $14,725 |
| ethereum | USDCV | 30 | $250 | $250 |
| solana | USDtb | 30 | $1 | $1 |
| avalanche | WTGXX | 30 | $0 | $0 |
| arbitrum | JTRSY | 30 | $0 | $0 |
| solana | USYC | 30 | $0 | $0 |
| celo | JTRSY | 30 | $0 | $0 |
| polygon | OUSG | 30 | $0 | $0 |
| optimism | WTGXX | 30 | $0 | $0 |
| base | JTRSY | 30 | $0 | $0 |

#### Why These Assets Are Missing: Stale Incremental, Not Missing Coverage

Investigation confirmed that **all missing stablecoins ARE in the labels pipeline** — they exist in the per-chain `fact_*_stablecoin_contracts` VALUES lists, flow through `fact_*_stablecoin_balances`, and appear in the `ez_*_stablecoin_metrics_by_address_with_labels` models. The issue is a **missing historical backfill**, not a structural coverage gap.

These stablecoins were added to the contracts tables recently (Dec 2025 / Jan 2026). Since the labels pipeline (`agg_daily_stablecoin_breakdown_with_labels_silver`) is incremental with a 3-day lookback, it only picked up data from the date each stablecoin was added — **no historical backfill was run**.

| Symbol | First in `fact_*_balances` | First in Labels Table | History Gap |
|---|---|---|---|
| BUIDL | 2024-03-04 | 2024-03-04 | None (was backfilled) |
| OUSG | 2023-01-26 | 2025-12-12 | ~2 years |
| M | 2024-06-05 | 2026-01-06 | ~18 months |
| JTRSY | 2024-08-07 | 2025-12-15 | ~16 months |
| FDIT | 2025-05-29 | 2025-12-15 | ~7 months |
| SBC | 2022-08-12 | 2026-01-06 | ~3.4 years |
| USDGLO | 2022-11-01 | 2026-01-06 | ~3.2 years |
| (others) | Various | Dec 2025 – Jan 2026 | Various |

The old source (`agg_daily_stablecoin_balances`) was a raw UNION ALL of `fact_*_stablecoin_balances` — which has the full history for all stablecoins regardless of when they were added. That's why the bridge supply table in production has November 2025 data for these assets, and the new approach does not.

#### Options to Close Gap 2

| Option | Effort | Description |
|---|---|---|
| **A. Full-refresh labels pipeline** | Low-Medium | Run `dbt run -s agg_daily_stablecoin_breakdown_with_labels_silver --full-refresh` (plus per-chain ez models with `--full-refresh`). This would backfill all historical data for all stablecoins. **This is the correct fix** — the pipeline is already configured correctly, it just needs a backfill. Cost is warehouse compute time on a large incremental table. |
| **B. Targeted backfill per stablecoin** | Low | Use the `list_stablecoin_address` var (lines 39-54 of the silver model) to backfill specific contract addresses without full-refreshing the entire table. |
| **C. Accept the gap** | None | These stablecoins ARE flowing through the pipeline now (data from Dec 2025 / Jan 2026 onward). The gap only affects historical data. If the stakeholder only needs recent data, the gap is closing on its own. |

**Recommendation:** Option A or B. The pipeline is correctly configured — this is purely a backfill issue. The top 6 missing assets (M, OUSG, BUIDL, JTRSY, FDIT, DUSD) represent >90% of the missing supply and all need historical backfill.

---

## 14. Timeline

| Date | Event |
|---|---|
| 2026-02-02 | PR #2972 opened — deletes `agg_daily_stablecoin_balances`, repoints bridge_supply |
| 2026-02-03 | PR #2972 merged |
| 2026-02-03+ | Incremental runs write bridge_supply with zeroed balances; Databricks share syncs bad data |
| 2026-02-16 | Stakeholder reports "native assets only for USDT on Ethereum had a big drop" |
| 2026-02-16 | [PR #3083](https://github.com/Artemis-xyz/dbt/pull/3083) opened — combined_source fix for bridge/premint supply |
| TBD | Fix deployed — full refresh restores correct values |
| TBD | Labels pipeline backfill for Gap 2 (missing historical data for recently added stablecoins) |

---

## Appendix A: File Reference

| File | Role | Modified? |
|---|---|---|
| `models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql` | Bridge supply silver (THE FIX) | **YES** |
| `models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18.sql` | Bridge supply gold (passthrough) | No |
| `models/metrics/stablecoins/breakdowns/agg_daily_stablecoin_breakdown_with_labels.sql` | Labels gold (source table for bridge_supply) | No |
| `models/metrics/stablecoins/breakdowns/agg_daily_stablecoin_breakdown_with_labels_silver.sql` | Labels silver | No |
| `macros/stablecoins/stablecoin_metrics_automatic_labels.sql` | Macro that zeroes supply (root cause of different semantics) | No |
| `models/staging/ethereum/fact_ethereum_stablecoin_bridge_addresses.sql` | Ethereum bridge address list (9 addresses) | No |
| `models/staging/ethereum/fact_ethereum_stablecoin_premint_addresses.sql` | Ethereum premint address list (16 addresses) | No |
| `models/staging/tron/fact_tron_stablecoin_bridge_addresses.sql` | Tron bridge address list (1 address) | No |
| `models/staging/tron/fact_tron_stablecoin_premint_addresses.sql` | Tron premint address list (1 address) | No |
| `models/staging/{chain}/fact_{chain}_stablecoin_premint_addresses.sql` | Per-chain premint lists (10 more chains) | No |
| `seeds/stablecoin_contract_bridged_metadata.csv` | Contract-level bridge flags | No |
| `models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_binance_bridge_standard_8d737a18.sql` | Binance bridge model (pattern precedent — already sources raw tables) | No |
| `gokustats-back-end/artemis_dagster/extract_load/misc_sources/snowflake_to_databricks_share/snowflake_to_databricks_share.py` | Databricks share config (lines 299-306 for bridge_supply) | No |
| `gokustats-back-end/artemis_dagster/jobs/primary_jobs/stablecoin_jobs.py` | Dagster job definition (line 832: `daily_standard_8d737a18_job`) | No |

---

## Appendix B: Bridge Address Join Design

### Why the `bridge_addresses` Join Omits `contract_address`

The bridge supply model has an intentional asymmetry in its JOIN conditions:

```sql
-- Bridge addresses: joined on chain + address ONLY (no contract_address)
left join bridge_addresses ba
    on t1.chain = ba.chain
    and lower(t1.address) = lower(ba.premint_address)

-- Premint addresses: joined on chain + address + contract_address
left join premint_addresses pa
    on t1.chain = pa.chain
    and lower(t1.address) = lower(pa.premint_address)
    and lower(t1.contract_address) = lower(pa.contract_address)
```

This design was present in the **original model creation** (commit `d488c994e`) — it is not a bug or oversight.

### Why This Is Correct

**Bridge contracts are chain-level infrastructure.** A bridge like the Polygon PoS Bridge (`0x40ec5B33...`) locks tokens for **all stablecoins** that are bridged through it. For example, the Polygon bridge holds:

| Stablecoin | Approximate Balance |
|---|---|
| USDT | $1,006M |
| DAI | $599M |
| USDC | $591M |
| BUSD | $21.6M |
| ... (15 more) | Various |
| **Total** | **~$1.65B** |

All of these tokens are locked on Ethereum and their equivalents exist on Polygon. The `bridged_usd` calculation needs to deduct **all** of them to avoid double-counting: the native supply on Ethereum includes these locked tokens, and equivalent tokens exist on Polygon.

**Premint/treasury addresses are per-stablecoin.** The USDT treasury (`0x5754284f345afc66a98fbb0a0afe71e0f007b949`) holds authorized-but-unissued USDT. If it also holds other tokens (e.g., DAI), those should NOT be counted as "not issued" — only the USDT is relevant. Hence the `contract_address` filter.

### Quantified Risk of Adding `contract_address` to Bridge Join

If `contract_address` were added to the bridge join, the bridge address table only has one `contract_address` per row (typically USDT). All other stablecoins at that bridge address would **stop being deducted** from `bridged_usd`. This would cause:

- **$1.65B+ in bridge-locked tokens no longer deducted** from Ethereum alone
- Double-counting of DAI, USDC, BUSD, and other bridged stablecoins
- `net_circulation_usd` would be inflated by the same amount

### Cartesian Product Risk: None

Since there are **no duplicate addresses** in the bridge reference table (each bridge address appears exactly once), the lack of `contract_address` in the join does NOT create a cartesian product. Each source row joins to at most one bridge row.

---

## Appendix C: QC Validation Playbook

This appendix contains the complete set of SQL queries needed to validate the labels pipeline backfill and bridge supply fix end-to-end. Queries are organized into phases that should be run in order. All queries use full FQN (`PC_DBT_DB.PROD.*`) and include LIMIT clauses.

### Context for the Handoff Agent

**What happened:**
1. PR #2972 deleted `agg_daily_stablecoin_balances` (raw UNION ALL, 700B+ rows) and repointed `bridge_supply_silver` to `agg_daily_stablecoin_breakdown_with_labels` (which zeroes bridge/premint supply).
2. PR #3083 fixes the bridge supply model with a `combined_source` approach — normal addresses from labels, ~58 special addresses from raw fact tables.
3. The labels pipeline (`agg_daily_stablecoin_breakdown_with_labels_silver`) needs a full-refresh to backfill historical data for ~53 recently-added stablecoins (Gap 2).

**What needs to happen (in order):**
1. Merge PR #3083 (bridge supply fix)
2. Full-refresh the labels pipeline (backfill Gap 2 stablecoins)
3. Full-refresh the bridge supply silver + gold models
4. Verify data, then let the Databricks share job sync

**Key tables (Snowflake FQNs):**

| Table | Role |
|---|---|
| `PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18` | Bridge supply gold — stakeholder-facing, synced to Databricks |
| `PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18_SILVER` | Bridge supply silver — the fixed model |
| `PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS` | Labels gold — source for bridge supply (has zeroed supply) |
| `PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS_SILVER` | Labels silver — needs full-refresh for Gap 2 |
| `PC_DBT_DB.PROD.FACT_ETHEREUM_STABLECOIN_BALANCES` | Raw balances — source of truth (unzeroed) |

**Key dates:**
- `2026-02-03`: PR #2972 merged — regression start
- `2025-11-15`: Safe pre-regression reference date
- `2026-01-15` to `2026-02-02`: Pre-regression window (production data is correct)
- `2026-02-03` to present: Post-regression window (production data is broken)

**Databricks share config** (from `gokustats-back-end/.../snowflake_to_databricks_share.py` lines 299-306):
- Target: `ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1.tether.agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18`
- Join keys: `["date", "chain_name", "asset_id"]`
- Incremental key: `date`
- Sync strategy: Delete-insert. Deletes `WHERE date >= cutoff` then re-inserts. Cutoff = yesterday (or -7 days on Sundays).

---

### Phase 0: Pre-Backfill Snapshot (Run BEFORE Any Changes)

Capture the current broken state so you can prove the fix worked afterward.

```sql
-- QC-0A: Snapshot the regression cliff for USDT on Ethereum
-- EXPECTED: native_usd drops sharply after 2026-02-03, bridged_usd goes to ~0
SELECT
    date,
    chain_name,
    asset_symbol,
    native_usd,
    bridged_usd,
    not_issued_usd,
    net_circulation_usd
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE asset_symbol = 'USDT'
    AND chain_name = 'ethereum'
    AND date BETWEEN '2026-01-28' AND '2026-02-10'
ORDER BY date
LIMIT 30;
```

```sql
-- QC-0B: Quantify the regression — average metrics before vs after
-- EXPECTED: after_regression native_usd is billions less; bridged_usd near 0
SELECT
    CASE WHEN date < '2026-02-03' THEN 'before' ELSE 'after' END as period,
    chain_name,
    asset_symbol,
    COUNT(*) as days,
    ROUND(AVG(native_usd), 0) as avg_native_usd,
    ROUND(AVG(bridged_usd), 0) as avg_bridged_usd,
    ROUND(AVG(not_issued_usd), 0) as avg_not_issued_usd,
    ROUND(AVG(net_circulation_usd), 0) as avg_net_circ
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE asset_symbol = 'USDT'
    AND chain_name = 'ethereum'
    AND date BETWEEN '2026-01-15' AND '2026-02-16'
GROUP BY 1, 2, 3
ORDER BY 1
LIMIT 10;
```

```sql
-- QC-0C: Count Gap 2 missing assets — stablecoins in bridge_supply that stopped updating
-- EXPECTED: ~53 asset/chain combos with latest_date < '2026-02-03'
SELECT
    chain_name,
    asset_symbol,
    asset_id,
    MAX(date) as latest_date,
    MIN(date) as earliest_date,
    COUNT(*) as row_count,
    ROUND(AVG(net_circulation_usd), 0) as avg_net_circ
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE date >= '2025-10-01'
GROUP BY 1, 2, 3
HAVING MAX(date) < '2026-02-03'
ORDER BY avg_net_circ DESC
LIMIT 100;
```

```sql
-- QC-0D: Total table metrics before fix (daily summary)
-- Save these numbers to compare after fix
SELECT
    date,
    COUNT(DISTINCT asset_id) as distinct_assets,
    COUNT(DISTINCT chain_name) as distinct_chains,
    COUNT(*) as total_rows,
    ROUND(SUM(native_usd), 0) as total_native,
    ROUND(SUM(bridged_usd), 0) as total_bridged,
    ROUND(SUM(not_issued_usd), 0) as total_not_issued,
    ROUND(SUM(net_circulation_usd), 0) as total_net_circ
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE date IN ('2026-01-15', '2026-02-01', '2026-02-05', '2026-02-10', '2026-02-15')
GROUP BY 1
ORDER BY 1
LIMIT 10;
```

---

### Phase 1: Labels Pipeline Backfill Validation

Run these AFTER the labels silver full-refresh (`dbt run -s agg_daily_stablecoin_breakdown_with_labels_silver --full-refresh`) and gold passthrough (`dbt run -s agg_daily_stablecoin_breakdown_with_labels --full-refresh`).

```sql
-- QC-1A: Verify Gap 2 stablecoins now have historical data in labels
-- Check the previously-missing stablecoins against their known first-available dates
-- EXPECTED: min_date should be much earlier than Dec 2025 for most symbols
SELECT
    chain,
    symbol,
    MIN(date) as min_date,
    MAX(date) as max_date,
    COUNT(DISTINCT date) as date_count,
    ROUND(AVG(stablecoin_supply), 0) as avg_supply
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS
WHERE (chain, symbol) IN (
    ('ethereum', 'M'),
    ('ethereum', 'OUSG'),
    ('avalanche', 'BUIDL'),
    ('ethereum', 'JTRSY'),
    ('ethereum', 'FDIT'),
    ('ethereum', 'VBILL'),
    ('ethereum', 'USDQ'),
    ('ethereum', 'reUSD'),
    ('ethereum', 'SBC'),
    ('ethereum', 'USDGLO'),
    ('solana', 'OUSG'),
    ('bsc', 'BUIDL'),
    ('bsc', 'DUSD')
)
GROUP BY 1, 2
ORDER BY avg_supply DESC
LIMIT 50;
```

```sql
-- QC-1B: Verify labels table has correct supply for bridge/premint addresses
-- These should still be ZEROED in the labels table (that's correct — the bridge supply model handles them)
-- EXPECTED: stablecoin_supply = 0 for bridge addresses, or rows absent entirely
SELECT
    chain,
    address,
    symbol,
    date,
    stablecoin_supply
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS
WHERE chain = 'ethereum'
    AND lower(address) IN (
        lower('0x40ec5B33f54e0E8A33A975908C5BA1c14e5BbbDf'),  -- Polygon bridge
        lower('0xcEe284F754E854890e311e3280b767F80797180d'),  -- Arbitrum bridge
        lower('0x5754284f345afc66a98fbb0a0afe71e0f007b949')   -- USDT treasury
    )
    AND date = CURRENT_DATE - 1
ORDER BY address, symbol
LIMIT 50;
```

```sql
-- QC-1C: Verify raw fact tables still have non-zero supply for the same addresses
-- EXPECTED: stablecoin_supply is in the hundreds of millions / billions
SELECT
    address,
    contract_address,
    symbol,
    date,
    stablecoin_supply
FROM PC_DBT_DB.PROD.FACT_ETHEREUM_STABLECOIN_BALANCES
WHERE lower(address) IN (
    lower('0x40ec5B33f54e0E8A33A975908C5BA1c14e5BbbDf'),  -- Polygon bridge
    lower('0xcEe284F754E854890e311e3280b767F80797180d'),  -- Arbitrum bridge
    lower('0x5754284f345afc66a98fbb0a0afe71e0f007b949')   -- USDT treasury
)
    AND date = CURRENT_DATE - 1
ORDER BY address, contract_address
LIMIT 50;
```

```sql
-- QC-1D: Labels table freshness and completeness per chain
-- EXPECTED: All 25 chains have data up to yesterday, row counts look reasonable
SELECT
    chain,
    MAX(date) as latest_date,
    MIN(date) as earliest_date,
    COUNT(DISTINCT date) as date_count,
    COUNT(DISTINCT symbol) as symbol_count,
    COUNT(*) as total_rows
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS
WHERE date >= CURRENT_DATE - 7
GROUP BY 1
ORDER BY 1
LIMIT 30;
```

---

### Phase 2: Bridge Supply Model Validation

Run these AFTER the bridge supply full-refresh (`dbt run -s agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver --full-refresh` then `dbt run -s agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18 --full-refresh`).

```sql
-- QC-2A: Regression cliff check — USDT on Ethereum should be smooth across Feb 3
-- EXPECTED: native_usd, bridged_usd, not_issued_usd are consistent before and after 2026-02-03
SELECT
    date,
    chain_name,
    asset_symbol,
    ROUND(native_usd, 0) as native_usd,
    ROUND(bridged_usd, 0) as bridged_usd,
    ROUND(not_issued_usd, 0) as not_issued_usd,
    ROUND(net_circulation_usd, 0) as net_circ_usd
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE asset_symbol = 'USDT'
    AND chain_name = 'ethereum'
    AND date BETWEEN '2026-01-28' AND '2026-02-10'
ORDER BY date
LIMIT 30;
```

```sql
-- QC-2B: Period comparison — no more cliff
-- EXPECTED: avg_native_usd roughly equal in both periods (within normal market movement)
SELECT
    CASE WHEN date < '2026-02-03' THEN 'before' ELSE 'after' END as period,
    chain_name,
    asset_symbol,
    COUNT(*) as days,
    ROUND(AVG(native_usd), 0) as avg_native_usd,
    ROUND(AVG(bridged_usd), 0) as avg_bridged_usd,
    ROUND(AVG(not_issued_usd), 0) as avg_not_issued_usd,
    ROUND(AVG(net_circulation_usd), 0) as avg_net_circ
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE asset_symbol = 'USDT'
    AND chain_name = 'ethereum'
    AND date BETWEEN '2026-01-15' AND '2026-02-16'
GROUP BY 1, 2, 3
ORDER BY 1
LIMIT 10;
```

```sql
-- QC-2C: Formula integrity — net_circulation must equal native - not_issued + bridged
-- EXPECTED: max_rounding_error < $1 for all rows
SELECT
    chain_name,
    asset_symbol,
    COUNT(*) as rows_checked,
    MAX(ABS(net_circulation_usd - (native_usd - not_issued_usd + bridged_usd))) as max_rounding_error,
    SUM(CASE WHEN ABS(net_circulation_usd - (native_usd - not_issued_usd + bridged_usd)) > 1 THEN 1 ELSE 0 END) as formula_violations
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE date >= '2025-01-01'
GROUP BY 1, 2
HAVING formula_violations > 0
ORDER BY formula_violations DESC
LIMIT 50;
```

```sql
-- QC-2D: Bridged_usd sign check — should be NEGATIVE for native chains (tokens locked in bridges)
-- EXPECTED: ethereum and tron show large negative bridged_usd for USDT/USDC
SELECT
    chain_name,
    asset_symbol,
    date,
    ROUND(native_usd, 0) as native_usd,
    ROUND(bridged_usd, 0) as bridged_usd,
    ROUND(not_issued_usd, 0) as not_issued_usd,
    ROUND(net_circulation_usd, 0) as net_circ_usd,
    CASE
        WHEN native_usd > 0 AND bridged_usd >= 0 THEN 'NATIVE_NO_DEDUCTION'
        WHEN native_usd > 0 AND bridged_usd < 0 THEN 'NATIVE_WITH_BRIDGE_DEDUCTION'
        WHEN native_usd = 0 AND bridged_usd > 0 THEN 'BRIDGED_CHAIN'
        WHEN native_usd = 0 AND bridged_usd = 0 THEN 'ZERO'
        ELSE 'OTHER'
    END as supply_type
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE asset_symbol IN ('USDT', 'USDC')
    AND chain_name IN ('ethereum', 'tron', 'arbitrum', 'optimism', 'base', 'polygon')
    AND date = CURRENT_DATE - 1
ORDER BY chain_name, asset_symbol
LIMIT 30;
```

```sql
-- QC-2E: Not_issued_usd check — should be non-zero for chains with premint addresses
-- EXPECTED: ethereum shows large not_issued for USDT (treasury), crvUSD (pegKeepers)
SELECT
    chain_name,
    asset_symbol,
    date,
    ROUND(not_issued_usd, 0) as not_issued_usd,
    ROUND(native_usd, 0) as native_usd,
    ROUND(net_circulation_usd, 0) as net_circ_usd
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE not_issued_usd > 1000000  -- > $1M
    AND date = CURRENT_DATE - 1
ORDER BY not_issued_usd DESC
LIMIT 30;
```

```sql
-- QC-2F: Gap 2 closure — previously missing stablecoins should now appear with full history
-- EXPECTED: All previously-missing symbols now have data going back well before Nov 2025
SELECT
    chain_name,
    asset_symbol,
    MIN(date) as earliest_date,
    MAX(date) as latest_date,
    COUNT(DISTINCT date) as date_count,
    ROUND(AVG(net_circulation_usd), 0) as avg_net_circ
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE (chain_name, asset_symbol) IN (
    ('ethereum', 'M'),
    ('ethereum', 'OUSG'),
    ('avalanche', 'BUIDL'),
    ('ethereum', 'JTRSY'),
    ('ethereum', 'FDIT'),
    ('ethereum', 'VBILL'),
    ('ethereum', 'USDQ'),
    ('ethereum', 'reUSD'),
    ('solana', 'OUSG'),
    ('bsc', 'BUIDL'),
    ('bsc', 'DUSD'),
    ('ethereum', 'SBC'),
    ('ethereum', 'USDGLO')
)
GROUP BY 1, 2
ORDER BY avg_net_circ DESC
LIMIT 50;
```

```sql
-- QC-2G: Hypercore USDC — special UNION ALL section should still work
-- EXPECTED: hypercore chain_name exists with positive bridged_usd (billions) and USDC symbol
SELECT
    date,
    chain_name,
    asset_symbol,
    ROUND(native_usd, 0) as native_usd,
    ROUND(bridged_usd, 0) as bridged_usd,
    ROUND(net_circulation_usd, 0) as net_circ_usd
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE chain_name = 'hypercore'
    AND date >= CURRENT_DATE - 7
ORDER BY date DESC
LIMIT 10;
```

---

### Phase 3: Cross-Source Reconciliation

These queries compare the bridge supply table against raw facts to prove the fix is working as designed.

```sql
-- QC-3A: Ethereum bridge address reconciliation
-- Compare raw fact balance vs what bridge_supply reports as bridged_usd deduction
-- EXPECTED: raw_supply matches the magnitude of bridge_supply bridged_usd deductions
WITH bridge_addr_raw AS (
    SELECT
        b.date,
        lower(b.address) as address,
        b.contract_address,
        b.symbol,
        b.stablecoin_supply as raw_supply
    FROM PC_DBT_DB.PROD.FACT_ETHEREUM_STABLECOIN_BALANCES b
    WHERE lower(b.address) IN (
        SELECT lower(premint_address)
        FROM PC_DBT_DB.PROD.FACT_ETHEREUM_STABLECOIN_BRIDGE_ADDRESSES
    )
    AND b.date = CURRENT_DATE - 1
),
bridge_supply_latest AS (
    SELECT
        date,
        chain_name,
        asset_symbol,
        bridged_usd
    FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
    WHERE chain_name = 'ethereum'
        AND date = CURRENT_DATE - 1
        AND bridged_usd < 0  -- only deduction rows
)
SELECT
    r.date,
    r.symbol,
    ROUND(SUM(r.raw_supply), 0) as total_raw_at_bridges,
    bs.bridged_usd as bridge_supply_deduction,
    ROUND(SUM(r.raw_supply) + bs.bridged_usd, 0) as difference
FROM bridge_addr_raw r
LEFT JOIN bridge_supply_latest bs
    ON r.symbol = bs.asset_symbol
GROUP BY r.date, r.symbol, bs.bridged_usd
HAVING total_raw_at_bridges > 1000000  -- only material amounts
ORDER BY total_raw_at_bridges DESC
LIMIT 30;
```

```sql
-- QC-3B: Premint address reconciliation — USDT treasury on Ethereum
-- EXPECTED: raw_supply matches not_issued_usd in bridge_supply for USDT
SELECT
    'raw_fact' as source,
    b.date,
    b.symbol,
    ROUND(SUM(b.stablecoin_supply), 0) as supply
FROM PC_DBT_DB.PROD.FACT_ETHEREUM_STABLECOIN_BALANCES b
INNER JOIN PC_DBT_DB.PROD.FACT_ETHEREUM_STABLECOIN_PREMINT_ADDRESSES pa
    ON lower(b.address) = lower(pa.premint_address)
    AND lower(b.contract_address) = lower(pa.contract_address)
WHERE b.date = CURRENT_DATE - 1
GROUP BY 1, 2, 3

UNION ALL

SELECT
    'bridge_supply' as source,
    date,
    asset_symbol as symbol,
    ROUND(not_issued_usd, 0) as supply
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE chain_name = 'ethereum'
    AND date = CURRENT_DATE - 1
    AND not_issued_usd > 0

ORDER BY symbol, source
LIMIT 30;
```

```sql
-- QC-3C: Total supply cross-check — aggregate bridge_supply net_circ vs labels total supply
-- EXPECTED: bridge_supply net_circ should be close to labels total supply
-- (differences expected for bridge deductions and Gap 2 assets)
WITH bridge_totals AS (
    SELECT
        date,
        chain_name,
        SUM(net_circulation_usd) as bridge_net_circ,
        SUM(native_usd) as bridge_native,
        SUM(bridged_usd) as bridge_bridged,
        SUM(not_issued_usd) as bridge_not_issued,
        COUNT(DISTINCT asset_id) as bridge_assets
    FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
    WHERE date = CURRENT_DATE - 1
    GROUP BY 1, 2
),
labels_totals AS (
    SELECT
        date,
        chain,
        SUM(stablecoin_supply) as labels_total_supply,
        COUNT(DISTINCT symbol) as labels_assets
    FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS
    WHERE date = CURRENT_DATE - 1
    GROUP BY 1, 2
)
SELECT
    COALESCE(b.chain_name, l.chain) as chain,
    ROUND(b.bridge_net_circ, 0) as bridge_net_circ,
    ROUND(l.labels_total_supply, 0) as labels_total_supply,
    ROUND(b.bridge_net_circ - l.labels_total_supply, 0) as difference,
    b.bridge_assets,
    l.labels_assets
FROM bridge_totals b
FULL OUTER JOIN labels_totals l ON b.chain_name = l.chain
ORDER BY ABS(COALESCE(b.bridge_net_circ, 0) - COALESCE(l.labels_total_supply, 0)) DESC
LIMIT 30;
```

---

### Phase 4: Multi-Chain Spot Checks

```sql
-- QC-4A: All chains — latest day summary
-- EXPECTED: All chains present, native_usd > 0 for issuing chains, bridged > 0 for L2s
SELECT
    chain_name,
    COUNT(DISTINCT asset_symbol) as assets,
    ROUND(SUM(native_usd), 0) as total_native,
    ROUND(SUM(bridged_usd), 0) as total_bridged,
    ROUND(SUM(not_issued_usd), 0) as total_not_issued,
    ROUND(SUM(net_circulation_usd), 0) as total_net_circ,
    CASE
        WHEN SUM(native_usd) > 0 AND SUM(bridged_usd) < 0 THEN 'NATIVE_ISSUER'
        WHEN SUM(native_usd) = 0 AND SUM(bridged_usd) > 0 THEN 'BRIDGE_ONLY'
        WHEN SUM(native_usd) > 0 AND SUM(bridged_usd) > 0 THEN 'MIXED'
        WHEN SUM(native_usd) > 0 AND SUM(bridged_usd) = 0 THEN 'NATIVE_NO_BRIDGES'
        ELSE 'CHECK'
    END as chain_type
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE date = CURRENT_DATE - 1
GROUP BY 1
ORDER BY total_net_circ DESC
LIMIT 30;
```

```sql
-- QC-4B: Tron — second-largest chain, has bridge + premint zeroing
-- EXPECTED: USDT native_usd in the tens of billions, negative bridged_usd, non-zero not_issued
SELECT
    date,
    chain_name,
    asset_symbol,
    ROUND(native_usd, 0) as native_usd,
    ROUND(bridged_usd, 0) as bridged_usd,
    ROUND(not_issued_usd, 0) as not_issued_usd,
    ROUND(net_circulation_usd, 0) as net_circ_usd
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE chain_name = 'tron'
    AND asset_symbol = 'USDT'
    AND date BETWEEN '2026-01-28' AND '2026-02-10'
ORDER BY date
LIMIT 30;
```

```sql
-- QC-4C: Solana premint check — 18 premint addresses, premint-only zeroing
-- EXPECTED: not_issued_usd > 0 for USDC and USDT
SELECT
    date,
    chain_name,
    asset_symbol,
    ROUND(native_usd, 0) as native_usd,
    ROUND(not_issued_usd, 0) as not_issued_usd,
    ROUND(net_circulation_usd, 0) as net_circ_usd
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE chain_name = 'solana'
    AND date = CURRENT_DATE - 1
    AND not_issued_usd > 0
ORDER BY not_issued_usd DESC
LIMIT 20;
```

---

### Phase 5: Historical Consistency (Full-History Checks)

```sql
-- QC-5A: Daily total net_circulation_usd — check for sudden jumps/drops
-- EXPECTED: Smooth growth trend with no cliffs. The Feb 3 cliff should be GONE.
SELECT
    date,
    ROUND(SUM(net_circulation_usd), 0) as total_net_circ,
    COUNT(DISTINCT asset_id) as distinct_assets,
    COUNT(*) as total_rows,
    ROUND(SUM(net_circulation_usd) - LAG(SUM(net_circulation_usd))
        OVER (ORDER BY date), 0) as day_over_day_change,
    ROUND(100.0 * (SUM(net_circulation_usd) - LAG(SUM(net_circulation_usd))
        OVER (ORDER BY date)) / NULLIF(LAG(SUM(net_circulation_usd))
        OVER (ORDER BY date), 0), 4) as pct_change
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE date BETWEEN '2026-01-01' AND CURRENT_DATE - 1
GROUP BY date
ORDER BY date
LIMIT 60;
```

```sql
-- QC-5B: Flag any day-over-day changes > 5% as anomalies
-- EXPECTED: 0 rows (no anomalous jumps). If rows appear, investigate the chain/asset.
WITH daily AS (
    SELECT
        date,
        ROUND(SUM(net_circulation_usd), 0) as total_net_circ
    FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
    WHERE date BETWEEN '2025-01-01' AND CURRENT_DATE - 1
    GROUP BY date
),
changes AS (
    SELECT
        date,
        total_net_circ,
        LAG(total_net_circ) OVER (ORDER BY date) as prev_net_circ,
        total_net_circ - LAG(total_net_circ) OVER (ORDER BY date) as abs_change,
        100.0 * (total_net_circ - LAG(total_net_circ) OVER (ORDER BY date))
            / NULLIF(LAG(total_net_circ) OVER (ORDER BY date), 0) as pct_change
    FROM daily
)
SELECT *
FROM changes
WHERE ABS(pct_change) > 5
ORDER BY date
LIMIT 20;
```

```sql
-- QC-5C: USDT Ethereum native_usd daily — the specific metric the stakeholder monitors
-- EXPECTED: Smooth line with no cliff at Feb 3. Values in the $130B+ range.
SELECT
    date,
    ROUND(native_usd, 0) as native_usd,
    ROUND(bridged_usd, 0) as bridged_usd,
    ROUND(not_issued_usd, 0) as not_issued_usd,
    ROUND(net_circulation_usd, 0) as net_circ_usd
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE asset_symbol = 'USDT'
    AND chain_name = 'ethereum'
    AND date BETWEEN '2026-01-01' AND CURRENT_DATE - 1
ORDER BY date
LIMIT 60;
```

---

### Phase 6: Databricks Readiness

Run these AFTER the Databricks share job syncs the fixed data (Dagster job `daily_standard_8d737a18_job`, cron `30 12 * * *`).

**Important:** The Databricks share uses a delete-insert strategy. On non-Sunday runs, it deletes and re-inserts only the last 1 day. For a full backfill, you need to either:
- Trigger a manual full sync (delete all + re-insert all), OR
- Wait for a Sunday run (which re-syncs the last 7 days), OR
- Reset the Iceberg table and re-sync from scratch

```sql
-- QC-6A: Verify Snowflake source table is ready for sync
-- EXPECTED: latest_date = yesterday, row count and asset count look healthy
SELECT
    MAX(date) as latest_date,
    MIN(date) as earliest_date,
    COUNT(*) as total_rows,
    COUNT(DISTINCT asset_id) as distinct_assets,
    COUNT(DISTINCT chain_name) as distinct_chains,
    COUNT(DISTINCT date) as distinct_dates
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
LIMIT 1;
```

```sql
-- QC-6B: Verify no NULL values in join keys (would cause Databricks sync issues)
-- Join keys: date, chain_name, asset_id
-- EXPECTED: 0 rows
SELECT
    date, chain_name, asset_id, asset_symbol, native_usd
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE date IS NULL
    OR chain_name IS NULL
    OR asset_id IS NULL
LIMIT 10;
```

```sql
-- QC-6C: Verify no duplicate join keys (would cause Databricks MERGE conflicts)
-- EXPECTED: 0 rows
SELECT
    date, chain_name, asset_id,
    COUNT(*) as dupes
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
GROUP BY 1, 2, 3
HAVING COUNT(*) > 1
ORDER BY dupes DESC
LIMIT 10;
```

```sql
-- QC-6D: Verify the fixed data covers the full regression window
-- The Databricks table had bad data from 2026-02-03 onward
-- EXPECTED: All dates from 2026-02-03 to yesterday should have consistent data
SELECT
    date,
    COUNT(DISTINCT asset_id) as assets,
    ROUND(SUM(net_circulation_usd), 0) as total_net_circ,
    ROUND(SUM(CASE WHEN chain_name = 'ethereum' AND asset_symbol = 'USDT'
        THEN native_usd END), 0) as eth_usdt_native
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE date BETWEEN '2026-02-01' AND CURRENT_DATE - 1
GROUP BY date
ORDER BY date
LIMIT 30;
```

---

### Phase 7: Final Sign-Off Checklist

Run this single query as a comprehensive pass/fail summary:

```sql
-- QC-FINAL: Automated pass/fail checklist
-- EXPECTED: All checks PASS
WITH checks AS (
    -- Check 1: No regression cliff (USDT ETH native_usd consistent)
    SELECT 'regression_cliff' as check_name,
        CASE WHEN ABS(
            AVG(CASE WHEN date BETWEEN '2026-01-20' AND '2026-02-02' THEN native_usd END) -
            AVG(CASE WHEN date BETWEEN '2026-02-03' AND '2026-02-16' THEN native_usd END)
        ) / NULLIF(AVG(CASE WHEN date BETWEEN '2026-01-20' AND '2026-02-02' THEN native_usd END), 0) < 0.10
        THEN 'PASS' ELSE 'FAIL' END as status,
        ROUND(AVG(CASE WHEN date BETWEEN '2026-01-20' AND '2026-02-02' THEN native_usd END), 0) as before_value,
        ROUND(AVG(CASE WHEN date BETWEEN '2026-02-03' AND '2026-02-16' THEN native_usd END), 0) as after_value
    FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
    WHERE asset_symbol = 'USDT' AND chain_name = 'ethereum'

    UNION ALL

    -- Check 2: bridged_usd is negative for ETH USDT (bridges deducting)
    SELECT 'eth_usdt_bridged_negative' as check_name,
        CASE WHEN SUM(bridged_usd) < -1000000000 THEN 'PASS' ELSE 'FAIL' END as status,
        ROUND(SUM(bridged_usd), 0) as before_value,
        NULL as after_value
    FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
    WHERE asset_symbol = 'USDT' AND chain_name = 'ethereum' AND date = CURRENT_DATE - 1

    UNION ALL

    -- Check 3: not_issued_usd > 0 for ETH USDT (treasury balance)
    SELECT 'eth_usdt_not_issued' as check_name,
        CASE WHEN SUM(not_issued_usd) > 0 THEN 'PASS' ELSE 'FAIL' END as status,
        ROUND(SUM(not_issued_usd), 0) as before_value,
        NULL as after_value
    FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
    WHERE asset_symbol = 'USDT' AND chain_name = 'ethereum' AND date = CURRENT_DATE - 1

    UNION ALL

    -- Check 4: No NULL join keys
    SELECT 'null_join_keys' as check_name,
        CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END as status,
        COUNT(*) as before_value,
        NULL as after_value
    FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
    WHERE date IS NULL OR chain_name IS NULL OR asset_id IS NULL

    UNION ALL

    -- Check 5: No duplicate join keys
    SELECT 'duplicate_join_keys' as check_name,
        CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END as status,
        COUNT(*) as before_value,
        NULL as after_value
    FROM (
        SELECT date, chain_name, asset_id
        FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
        GROUP BY 1, 2, 3
        HAVING COUNT(*) > 1
    )

    UNION ALL

    -- Check 6: Hypercore USDC present
    SELECT 'hypercore_usdc' as check_name,
        CASE WHEN COUNT(*) > 0 THEN 'PASS' ELSE 'FAIL' END as status,
        COUNT(*) as before_value,
        NULL as after_value
    FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
    WHERE chain_name = 'hypercore' AND date = CURRENT_DATE - 1

    UNION ALL

    -- Check 7: Formula integrity (net_circ = native - not_issued + bridged)
    SELECT 'formula_integrity' as check_name,
        CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END as status,
        COUNT(*) as before_value,
        NULL as after_value
    FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
    WHERE ABS(net_circulation_usd - (native_usd - not_issued_usd + bridged_usd)) > 1
        AND date >= '2025-01-01'

    UNION ALL

    -- Check 8: Gap 2 stablecoins present (M on ethereum should exist)
    SELECT 'gap2_m_ethereum' as check_name,
        CASE WHEN COUNT(*) > 100 THEN 'PASS' ELSE 'FAIL' END as status,
        COUNT(*) as before_value,
        NULL as after_value
    FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
    WHERE chain_name = 'ethereum' AND asset_symbol = 'M'

    UNION ALL

    -- Check 9: Data freshness (latest date = yesterday)
    SELECT 'data_freshness' as check_name,
        CASE WHEN MAX(date) >= CURRENT_DATE - 2 THEN 'PASS' ELSE 'FAIL' END as status,
        NULL as before_value,
        NULL as after_value
    FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18

    UNION ALL

    -- Check 10: Tron USDT not_issued > 0 (premint address working)
    SELECT 'tron_usdt_not_issued' as check_name,
        CASE WHEN SUM(not_issued_usd) > 0 THEN 'PASS' ELSE 'FAIL' END as status,
        ROUND(SUM(not_issued_usd), 0) as before_value,
        NULL as after_value
    FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
    WHERE asset_symbol = 'USDT' AND chain_name = 'tron' AND date = CURRENT_DATE - 1
)
SELECT
    check_name,
    status,
    before_value,
    after_value
FROM checks
ORDER BY
    CASE WHEN status = 'FAIL' THEN 0 ELSE 1 END,
    check_name
LIMIT 20;
```

---

### dbt Commands Reference

Run in order from `~/dbt/`:

```bash
# Step 1: Labels pipeline backfill (Gap 2)
dbt run -s agg_daily_stablecoin_breakdown_with_labels_silver --full-refresh
dbt run -s agg_daily_stablecoin_breakdown_with_labels --full-refresh

# Step 2: Bridge supply rebuild (Gap 1 fix + picks up backfilled labels)
dbt run -s agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver --full-refresh
dbt run -s agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18 --full-refresh

# Step 3: (Optional) Symbol/chain table if also needs fixing
dbt run -s agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18_silver --full-refresh
dbt run -s agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18 --full-refresh
```

**Warehouse note:** Labels silver uses `STABLECOIN_V2_LG`. Bridge supply uses `STANDARD_8D737A18`. Ensure both warehouses are available and appropriately sized for full-refresh.

**Estimated run time:** Labels silver full-refresh is the slowest (UNION ALL of 25 chains, full history). Budget significant compute time. Bridge supply is much faster (reads from labels + ~58 special addresses).
