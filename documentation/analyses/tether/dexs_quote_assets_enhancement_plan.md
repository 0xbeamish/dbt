# dexs_quote_assets Enhancement Plan

**Model:** `models/staging/standard_8d737a18/dexs_quote_assets.sql`
**Date:** 2026-02-25
**Status:** Tech debt triage and enhancement roadmap

---

## 1. Current State Summary

### What the Model Does

`dexs_quote_assets` aggregates DEX swap volume by **(date, chain, exchange, quote_asset)** across 5 chains and 7 data sources. It classifies each swap's "from" token into a quote-asset bucket (USDT, USDC, WBTC, WETH, SOL, Other stablecoins, Other crypto) and sums daily volume in USD.

### Output Schema

| Column | Type | Description |
|--------|------|-------------|
| `date_day` | DATE | Trade date |
| `chain_name` | VARCHAR | Chain name (ethereum, base, arbitrum, bsc, solana) |
| `chain_id` | INT | Chain identifier (1, 56, 8453, 42161, 900) |
| `exchange_name` | VARCHAR | DEX platform name (e.g., uniswap-v3, raydium, pumpswap) |
| `quote_asset` | VARCHAR | Classified quote asset bucket |
| `quote_volume_usd` | FLOAT | Daily aggregated volume in USD |
| `trades` | INT | Count of distinct transactions |

### Upstream Dependencies

| Source | Type | Chain | Provider |
|--------|------|-------|----------|
| `BASE_FLIPSIDE_DEFI.ez_dex_swaps` | source | Base | Flipside |
| `ETHEREUM_FLIPSIDE_DEFI.ez_dex_swaps` | source | Ethereum | Flipside |
| `ARBITRUM_FLIPSIDE_DEFI.ez_dex_swaps` | source | Arbitrum | Flipside |
| `BSC_FLIPSIDE_DEFI.ez_dex_swaps` | source | BSC | Flipside |
| `SOLANA_FLIPSIDE_DEFI.ez_dex_swaps` | source | Solana | Flipside |
| `fact_pumpswap_trades` | ref | Solana | Artemis (Goldsky + decode) |
| `fact_pumpfun_trades_full_history` | ref | Solana | Artemis (Goldsky + decode) |

### Downstream Consumers

This is a **terminal table** in the Tether delivery suite (schema `standard_8d737a18`). It is consumed directly via Snowflake by the Tether data team and the Bloomberg integration pipeline. There are no downstream dbt models that `{{ ref() }}` this table.

### Lineage Diagram

```
Flipside ez_dex_swaps (5 chains) ──┐
                                    │
fact_pumpswap_trades ──────────────├──> dexs_quote_assets ──> [Tether / Bloomberg]
                                    │
fact_pumpfun_trades_full_history ──┘
```

---

## 2. Issues Found

### CRITICAL

#### 2.1 ~~No outlier filter on Solana sources~~ — RESOLVED

**Severity:** Critical
**Status:** Fixed in `refactor/dexs-quote-assets-cleanup`
**Sources affected:** All 7 sources (not just Solana)

The log10 price-ratio outlier filter (`|log10(amount_in_usd) - log10(amount_out_usd)| < 2`) was applied to the 4 EVM Flipside sources but was absent from all 3 Solana sources.

During investigation, we discovered a deeper issue: the original filter lacked a **NULL-guard** and was silently rejecting legitimate single-sided-price swaps on EVM too. Flipside leaves USD amounts NULL when it lacks a price for a token (common for memecoins, new launches, obscure LPs). NULL rates across chains:

| Chain | in_null% | out_null% |
|-------|---------|----------|
| Solana | 57% | 66% |
| Base | 52% | 52% |
| BSC | 44% | 45% |
| Arbitrum | 41% | 41% |
| Ethereum | 38% | 40% |

Without the guard, `COALESCE(NULLIF(NULL, 0), 1)` mapped NULL → `log10(1) = 0`, causing any swap with >$100 on the priced side and NULL on the other to exceed the 100x threshold and be rejected. This conflated two distinct scenarios:
- **Single-sided price** (one side NULL): legitimate swap, just can't cross-check — should pass through
- **Both sides priced but >100x apart**: stale price contamination — should reject

**Fix applied:** Added NULL-guard to all 7 sources:
```sql
AND (
    amount_in_usd IS NULL
    OR amount_out_usd IS NULL
    OR ABS(LN(...) / LN(10) - LN(...) / LN(10)) < 2
)
```
This passes single-sided swaps through (volume picked up via COALESCE) and only rejects truly mispriced swaps where both USD amounts exist but diverge >100x.

---

### HIGH

#### 2.2 Quote asset classification is direction-dependent

**Severity:** High
**Affects:** All sources

The `quote_asset` CASE expression only examines `symbol_in` (the "from" token) for classification, with the sole exception of USDT which checks both `symbol_in` and `symbol_out`.

This means classification depends on swap direction:
- **ETH -> USDC** is classified as `"WETH"` (because symbol_in = ETH)
- **USDC -> ETH** is classified as `"USDC"` (because symbol_in = USDC)

Both swaps represent the same ETH/USDC pair, but they contribute volume to different quote-asset buckets depending on which token the swapper sold. For USDT the model explicitly handles both directions, but for all other assets it does not.

**Impact:** Quote asset volume attribution is inconsistent. A DEX where users mostly buy ETH (selling USDC) will show higher USDC volume than one where users mostly sell ETH, even if total pair volume is identical.

**Fix:** Implement bidirectional classification with a priority hierarchy. For any swap where one side is a "known" quote asset and the other is a "lesser" asset, classify by the higher-priority side regardless of direction. Priority: USDT > USDC > Other stablecoins > WBTC > WETH > SOL > Other crypto.

#### 2.3 Hardcoded stablecoin/asset lists will silently go stale

**Severity:** High
**Affects:** Quote asset CASE expression

The lists of token symbols used for classification are hardcoded in the CASE expression:
- BTC variants: `WBTC, BTC, cbBTC`
- ETH variants: `WETH, ETH`
- SOL variants: `SOL, WSOL, JITOSOL, MSOL, BSOL, JUPSOL`
- Other stablecoins: `USDe, USDS, DAI, FDUSD, BUIDL, USDTB, USD0, PYUSD, sUSD, USDY`

New assets that should be classified are already being missed:
- **USDT0** (Tether's omnichain USDT) is not in any list, so it falls into "Other crypto"
- **RLUSD** (Ripple USD) launched in late 2024 and is not classified
- **wstETH**, **rETH**, **cbETH** (ETH LSTs) are not grouped with ETH
- **tBTC** is not grouped with WBTC

As new stablecoins, wrapped assets, and LSTs launch, they silently fall into "Other crypto" unless someone manually updates this CASE expression.

**Impact:** Gradual erosion of classification accuracy over time. Volume from new major stablecoins like USDT0 is misattributed.

**Fix:** Extract the classification lists into a dbt seed table or a dimension ref that can be maintained independently and version-controlled with clear ownership.

---

### MEDIUM

#### 2.4 cbBTC grouped with WBTC may not be appropriate

**Severity:** Medium

`cbBTC` (Coinbase Wrapped BTC) is grouped with `WBTC` under the label "WBTC". While both are wrapped Bitcoin, they are distinct assets with different custody models, bridge mechanisms, and risk profiles. For Tether's analysis (USDT market share), the grouping is likely fine since both represent "BTC-denominated trading". However, for other downstream uses, conflating them may be misleading.

**Impact:** Low for current use case; potentially misleading if the data is repurposed.

#### 2.5 Inconsistent casing normalization across Solana sources

**Severity:** Medium

The pumpswap and pump.fun sources apply `UPPER()` to symbol columns before the CASE comparison, but the Solana Flipside `ez_dex_swaps` source does **not** apply `UPPER()`. If Flipside returns lowercase or mixed-case symbols for Solana tokens, they will fail to match the CASE branches (which use uppercase literals like `'USDT'`, `'USDC'`, etc.) and fall into "Other crypto".

**Impact:** Potential misclassification of Solana Flipside DEX trades if symbols arrive in non-uppercase.

**Fix:** Apply `UPPER()` consistently to all Solana sources, or normalize in a staging CTE.

#### 2.6 Pumpswap fee filter is undocumented

**Severity:** Medium

The pumpswap source has `WHERE fee < 100` but this condition is not documented. It is unclear whether `fee` is in USD, SOL, basis points, or another unit. From reading `fact_pumpswap_trades.sql`, the `fee` column is calculated as `(protocol_fee / POW(10, decimals)) * price`, making it a USD value. So `fee < 100` filters out trades with protocol fees exceeding $100 USD.

**Impact:** None if the intent is correct, but the magic number makes the filter fragile and hard to maintain.

#### 2.7 Base MEV address filter is a single hardcoded address

**Severity:** Medium

The Base source excludes `origin_from_address = '0xf14149bde6f7e2573f38aceda6220d7dfff66592'` as a "high volume MEV address." This is:
1. Only applied to Base (other chains have MEV bots too)
2. Only a single address (MEV bots use many addresses)
3. Hardcoded with no documentation of why this specific address was chosen

**Impact:** Incomplete MEV filtering. If this address changes or new MEV addresses emerge, the filter becomes stale.

---

### LOW

#### 2.8 The $10B volume cap is partially redundant with the outlier filter

**Severity:** Low

The final `WHERE volume < 10000000000` (filter out rows with > $10B aggregated daily volume) serves as a catch-all for extreme outliers. For EVM sources that already have the per-swap log10 outlier filter, this cap is rarely triggered. For Solana sources (which lack the outlier filter), this cap is the *only* protection against erroneous volume -- but it only catches cases where bad data aggregates to > $10B in a single (date, chain, exchange, quote_asset) group.

**Impact:** Minimal for EVM; partially effective for Solana but not a substitute for per-swap filtering.

#### 2.9 QUALIFY deduplication has arbitrary tie-breaking

**Severity:** Low

The `QUALIFY ROW_NUMBER() OVER (PARTITION BY ... ORDER BY date_day DESC) = 1` clause orders by `date_day` which is already in the partition key, making the ordering non-deterministic among duplicates. In practice, the GROUP BY should prevent true duplicates within a single source, but the UNION ALL of 7 sources could theoretically produce two rows with the same (date, chain, exchange, quote_asset) if the same exchange name appears in multiple sources. The current QUALIFY silently picks one arbitrarily.

**Impact:** Minimal in practice; the QUALIFY is a safety net that rarely activates.

---

### RISK

#### 2.10 Flipside `ez_dex_swaps` is an uncontrolled external dependency

**Severity:** Risk (external)

Five of the seven data sources are Flipside's `ez_dex_swaps` tables. These are maintained by Flipside and can change without notice:
- **Column renames** (e.g., `symbol_in` -> `token_in_symbol`) would break the model
- **Pricing methodology changes** (e.g., switching from CoinGecko to a different oracle) could shift USD values
- **Coverage changes** (e.g., adding/removing DEX protocols) could cause volume jumps or drops
- **Schema changes** (e.g., adding new columns, changing data types)
- **Data lag** (Flipside's pipeline delays affect freshness)

There are currently **no source freshness tests** or **schema validation tests** on these Flipside sources in the dbt project.

**Impact:** Silent data quality degradation or hard failures with no advance warning.

#### 2.11 No data freshness or row count anomaly detection

**Severity:** Risk (operational)

The model has no dbt tests configured:
- No `dbt_utils.recency` test to verify data freshness
- No row count anomaly detection (e.g., dbt_expectations)
- No `not_null` tests on critical columns (date_day, chain_name, volume)
- No `accepted_values` test on quote_asset to catch new unexpected categories

The Tether delivery suite testing guide (in `documentation/analyses/tether_delivery_suite_testing_guide.md`) explicitly identifies `dexs_quote_assets` as having **zero tests**.

**Impact:** Data quality issues can persist for days before being noticed by downstream consumers.

---

## 3. Enhancement Roadmap

### Phase 1: Quick Wins (1-2 days, low risk)

These changes are backward-compatible and can be deployed without schema changes.

| # | Enhancement | Issue(s) | Effort | Status |
|---|-------------|----------|--------|--------|
| 1.1 | Apply NULL-guarded outlier filter to all 7 sources | 2.1 (Critical) | Small | ✅ COMPLETED |
| 1.2 | Apply `UPPER()` to Solana Flipside ez_dex_swaps symbols | 2.5 (Medium) | Trivial | 📋 PENDING |
| 1.3 | Add inline comment for pumpswap fee filter | 2.6 (Medium) | Trivial | ✅ COMPLETED |
| 1.4 | Add USDT0 and RLUSD to stablecoin lists | 2.3 (High, partial) | Trivial | 📋 PENDING |
| 1.5 | Add basic dbt tests: not_null, accepted_values, recency | 2.11 (Risk) | Small | 📋 PENDING |

**Deployment:** `dbt run -s dexs_quote_assets --full-refresh` (from `~/dbt/`)

### Phase 2: Structural Improvements (3-5 days, medium risk)

These changes improve maintainability and require a `--full-refresh`.

| # | Enhancement | Issue(s) | Effort |
|---|-------------|----------|--------|
| 2.1 | Extract asset classification lists to a seed table (`seed_quote_asset_symbols.csv`) | 2.3 (High) | Medium |
| 2.2 | Extract chain configs (chain_id map, MEV addresses, etc.) to a seed or macro | 2.7 (Medium) | Medium |
| 2.3 | Add wstETH, rETH, cbETH to ETH variants; tBTC to BTC variants | 2.3 (High, partial) | Small |
| 2.4 | Add source freshness tests on Flipside ez_dex_swaps | 2.10 (Risk) | Small |
| 2.5 | Add dbt_expectations row count anomaly tests | 2.11 (Risk) | Small |

**Seed table design for `seed_quote_asset_symbols.csv`:**
```csv
symbol,quote_asset_bucket,priority
USDT,USDT,1
USDC,USDC,2
WBTC,WBTC,3
BTC,WBTC,3
cbBTC,WBTC,3
tBTC,WBTC,3
WETH,WETH,4
ETH,WETH,4
wstETH,WETH,4
rETH,WETH,4
cbETH,WETH,4
SOL,SOL,5
WSOL,SOL,5
JITOSOL,SOL,5
MSOL,SOL,5
BSOL,SOL,5
JUPSOL,SOL,5
USDe,Other stablecoins,6
USDS,Other stablecoins,6
DAI,Other stablecoins,6
FDUSD,Other stablecoins,6
BUIDL,Other stablecoins,6
USDTB,Other stablecoins,6
USD0,Other stablecoins,6
PYUSD,Other stablecoins,6
sUSD,Other stablecoins,6
USDY,Other stablecoins,6
USDT0,Other stablecoins,6
RLUSD,Other stablecoins,6
```

### Phase 3: Quality and Accuracy (5-10 days, higher risk)

These changes affect the output data and require validation against current production values.

| # | Enhancement | Issue(s) | Effort |
|---|-------------|----------|--------|
| 3.1 | Implement bidirectional quote asset classification using priority hierarchy | 2.2 (High) | Large |
| 3.2 | Add MEV address dimension table and apply cross-chain MEV filtering | 2.7 (Medium) | Medium |
| 3.3 | Consider separating cbBTC from WBTC into its own bucket | 2.4 (Medium) | Small |
| 3.4 | Add data reconciliation tests comparing volume against alternative sources | New | Large |
| 3.5 | Replace magic-number fee filter with a configurable dbt variable | 2.6 (Medium) | Small |

**Bidirectional classification approach (3.1):**

Instead of only checking `symbol_in`, check both sides and classify by the higher-priority token:

```sql
CASE
    WHEN symbol_in = 'USDT' OR symbol_out = 'USDT' THEN 'USDT'
    WHEN symbol_in = 'USDC' OR symbol_out = 'USDC' THEN 'USDC'
    WHEN symbol_in IN (...stablecoins) OR symbol_out IN (...stablecoins) THEN 'Other stablecoins'
    WHEN symbol_in IN ('WBTC','BTC','cbBTC') OR symbol_out IN ('WBTC','BTC','cbBTC') THEN 'WBTC'
    WHEN symbol_in IN ('WETH','ETH') OR symbol_out IN ('WETH','ETH') THEN 'WETH'
    WHEN symbol_in IN ('SOL','WSOL',...) OR symbol_out IN ('SOL','WSOL',...) THEN 'SOL'
    ELSE 'Other crypto'
END
```

This ensures ETH/USDC is always classified as "USDC" regardless of direction, because USDC has higher priority than WETH. And USDT/USDC is always classified as "USDT" because USDT has the highest priority.

**WARNING:** This is a breaking change in the data. It will shift volume between quote-asset buckets. Requires:
1. Parallel run comparing old vs new classification
2. Quantify the delta per (chain, exchange, quote_asset)
3. Communicate changes to Tether/Bloomberg before deploying

---

## 4. Upstream Risk Register

### Flipside ez_dex_swaps

| Risk | Likelihood | Impact | Mitigation |
|------|-----------|--------|------------|
| Column rename (e.g., `symbol_in` -> `token_in_symbol`) | Low | Critical (hard failure) | Add source schema tests; pin to known column set |
| Pricing methodology change | Medium | High (silent data drift) | Add volume anomaly detection; cross-reference with CoinGecko/CoinMarketCap |
| DEX coverage change (add/remove protocols) | Medium | Medium (volume jumps/drops) | Monitor distinct exchange_name counts per chain per day |
| Data lag (>24h delay) | Medium | High (stale Bloomberg data) | Add `dbt_utils.recency` source freshness test with 24h threshold |
| Schema change (new columns, type changes) | Low | Low (benign if additive) | Source schema tests |
| Table dropped or renamed | Very Low | Critical (hard failure) | Alerting on dbt run failures |

### Artemis Models (fact_pumpswap_trades, fact_pumpfun_trades_full_history)

| Risk | Likelihood | Impact | Mitigation |
|------|-----------|--------|------------|
| Upstream decode failure (IDL change) | Medium | High (missing Solana data) | Row count tests on source models |
| Price join failure (Flipside hourly prices unavailable) | Medium | High (NULL USD amounts) | Test for NULL rate in swap_from_amount_usd |
| Schema change from refactor | Low | Medium | Ref pinning; test column existence |

### General Risks

| Risk | Likelihood | Impact | Mitigation |
|------|-----------|--------|------------|
| New major stablecoin launched (not in classification) | High (yearly) | Medium (volume misattributed) | Quarterly review of "Other crypto" volume spikes; seed table approach |
| New major chain needed | Medium | Low (just add config) | Chain config is now centralized; adding a new chain is a single config block |
| Incremental logic misses data older than 3 days | Low | Medium (permanent data gap) | Periodic full-refresh schedule (monthly recommended) |

---

## 5. Testing Recommendations

### Minimum Viable Test Suite

Add to a `schema.yml` in `models/staging/standard_8d737a18/`:

```yaml
models:
  - name: dexs_quote_assets
    description: "Daily DEX swap volume by chain, exchange, and quote asset classification"
    columns:
      - name: date_day
        tests:
          - not_null
      - name: chain_name
        tests:
          - not_null
          - accepted_values:
              values: ['ethereum', 'base', 'arbitrum', 'bsc', 'solana']
      - name: chain_id
        tests:
          - not_null
          - accepted_values:
              values: [1, 56, 8453, 42161, 900]
      - name: quote_asset
        tests:
          - not_null
          - accepted_values:
              values: ['USDT', 'Quote assets for USDT', 'USDC', 'WBTC', 'WETH', 'SOL', 'Other stablecoins', 'Other crypto']
      - name: quote_volume_usd
        tests:
          - not_null
      - name: trades
        tests:
          - not_null
    tests:
      - dbt_utils.recency:
          datepart: day
          field: date_day
          interval: 3
```

### Diagnostic Queries

```sql
-- Check for unexpected quote_asset values (should be empty if classification is complete)
SELECT DISTINCT quote_asset, COUNT(*) as row_count
FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS
GROUP BY 1
ORDER BY 2 DESC
LIMIT 20;

-- Check data freshness per chain
SELECT chain_name, MAX(date_day) as latest_date, DATEDIFF('day', MAX(date_day), CURRENT_DATE) as days_stale
FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS
GROUP BY 1
ORDER BY 3 DESC
LIMIT 10;

-- Look for volume spikes in "Other crypto" (may indicate misclassified new tokens)
SELECT date_day, chain_name, SUM(quote_volume_usd) as other_crypto_volume
FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS
WHERE quote_asset = 'Other crypto'
  AND date_day >= CURRENT_DATE - 30
GROUP BY 1, 2
ORDER BY 3 DESC
LIMIT 30;
```

---

## 6. Post-Merge Diagnostic Queries: Single-Sided Swap Investigation

After shipping the NULL-guard fix, single-sided-price swaps (where Flipside has no price
for one token) will flow through to production. BSC in particular has significant volume
from PancakeSwap-v2 memecoin swaps where WBNB is priced but the counterpart token is not.

These queries help assess data quality, identify wash trading, and inform whether
per-swap caps or additional filtering are needed.

### 6.1 Before/After Volume Comparison

Run immediately after `--full-refresh` to confirm the impact matches expectations.

```sql
-- Compare post-refresh production totals against pre-refresh baseline
-- Save pre-refresh results first, then run this after refresh
SELECT
    chain_name,
    COUNT(*) as row_count,
    SUM(quote_volume_usd) as total_volume,
    SUM(trades) as total_trades
FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS
WHERE date_day >= CURRENT_DATE - 30
GROUP BY 1
ORDER BY 3 DESC;
```

### 6.2 Single-Sided Swap Volume by Chain and DEX

Identifies which chain/DEX combinations are driving single-sided volume.

```sql
-- Per-chain, per-DEX breakdown of single-sided swaps (EVM)
-- Run against each Flipside source to understand composition
SELECT
    'bsc' as chain,
    platform as dex,
    COUNT(*) as single_sided_count,
    SUM(COALESCE(amount_out_usd, amount_in_usd)) as volume,
    ROUND(MEDIAN(COALESCE(amount_out_usd, amount_in_usd)), 2) as median_swap,
    ROUND(AVG(COALESCE(amount_out_usd, amount_in_usd)), 2) as avg_swap,
    MAX(COALESCE(amount_out_usd, amount_in_usd)) as max_swap,
    COUNT(CASE WHEN COALESCE(amount_out_usd, amount_in_usd) > 1000000 THEN 1 END) as swaps_over_1m,
    SUM(CASE WHEN COALESCE(amount_out_usd, amount_in_usd) > 1000000
        THEN COALESCE(amount_out_usd, amount_in_usd) ELSE 0 END) as volume_from_1m_plus
FROM BSC_FLIPSIDE.DEFI.EZ_DEX_SWAPS
WHERE (amount_in_usd IS NULL OR amount_out_usd IS NULL)
AND COALESCE(amount_out_usd, amount_in_usd) IS NOT NULL
AND block_timestamp >= CURRENT_DATE - 30
GROUP BY 1, 2
ORDER BY 4 DESC
LIMIT 20;
```

### 6.3 BSC Junk Token Identification

Flags tokens with suspiciously high single-sided volume relative to trade count.

```sql
-- Top unpriced tokens by volume on BSC (the NULL side of single-sided swaps)
-- High volume with few unique swappers = likely wash trading
SELECT
    CASE WHEN amount_in_usd IS NULL THEN symbol_in ELSE symbol_out END as unpriced_token,
    CASE WHEN amount_in_usd IS NOT NULL THEN symbol_in ELSE symbol_out END as priced_token,
    COUNT(*) as swap_count,
    COUNT(DISTINCT origin_from_address) as unique_swappers,
    SUM(COALESCE(amount_out_usd, amount_in_usd)) as total_volume,
    ROUND(AVG(COALESCE(amount_out_usd, amount_in_usd)), 2) as avg_swap,
    ROUND(MEDIAN(COALESCE(amount_out_usd, amount_in_usd)), 2) as median_swap,
    MAX(COALESCE(amount_out_usd, amount_in_usd)) as max_swap,
    ROUND(SUM(COALESCE(amount_out_usd, amount_in_usd)) / NULLIF(COUNT(DISTINCT origin_from_address), 0), 2) as volume_per_swapper
FROM BSC_FLIPSIDE.DEFI.EZ_DEX_SWAPS
WHERE (amount_in_usd IS NULL OR amount_out_usd IS NULL)
AND COALESCE(amount_out_usd, amount_in_usd) > 100
AND block_timestamp >= CURRENT_DATE - 30
GROUP BY 1, 2
ORDER BY 5 DESC
LIMIT 50;
```

### 6.4 Wash Trade Detection Heuristics

Identifies single-sided swaps with patterns consistent with wash trading:
high volume per swapper, extreme max/median ratio, few unique addresses.

```sql
-- Flag likely wash-traded tokens: volume_per_swapper > $1M or max/median > 1000x
WITH token_stats AS (
    SELECT
        CASE WHEN amount_in_usd IS NULL THEN symbol_in ELSE symbol_out END as token,
        platform as dex,
        COUNT(*) as swap_count,
        COUNT(DISTINCT origin_from_address) as unique_swappers,
        SUM(COALESCE(amount_out_usd, amount_in_usd)) as total_volume,
        MEDIAN(COALESCE(amount_out_usd, amount_in_usd)) as median_swap,
        MAX(COALESCE(amount_out_usd, amount_in_usd)) as max_swap
    FROM BSC_FLIPSIDE.DEFI.EZ_DEX_SWAPS
    WHERE (amount_in_usd IS NULL OR amount_out_usd IS NULL)
    AND COALESCE(amount_out_usd, amount_in_usd) > 100
    AND block_timestamp >= CURRENT_DATE - 30
    GROUP BY 1, 2
    HAVING total_volume > 1000000
)
SELECT
    token,
    dex,
    swap_count,
    unique_swappers,
    total_volume,
    ROUND(median_swap, 2) as median_swap,
    ROUND(max_swap, 2) as max_swap,
    ROUND(max_swap / NULLIF(median_swap, 0), 0) as max_median_ratio,
    ROUND(total_volume / NULLIF(unique_swappers, 0), 2) as vol_per_swapper,
    CASE
        WHEN unique_swappers <= 3 THEN 'LIKELY_WASH'
        WHEN total_volume / NULLIF(unique_swappers, 0) > 1000000 THEN 'LIKELY_WASH'
        WHEN max_swap / NULLIF(median_swap, 0) > 10000 THEN 'SUSPICIOUS'
        ELSE 'PROBABLY_OK'
    END as wash_flag
FROM token_stats
ORDER BY total_volume DESC
LIMIT 50;
```

### 6.5 Per-Swap Cap Impact Analysis

Evaluates what a hypothetical per-swap volume cap would remove, to inform whether
to add one in a follow-up PR.

```sql
-- Impact of various per-swap caps on single-sided BSC volume
-- Helps decide the right threshold if we add a cap
SELECT
    cap_usd,
    COUNT(*) as swaps_removed,
    SUM(vol) as volume_removed,
    ROUND(100.0 * SUM(vol) / (SELECT SUM(COALESCE(amount_out_usd, amount_in_usd))
        FROM BSC_FLIPSIDE.DEFI.EZ_DEX_SWAPS
        WHERE (amount_in_usd IS NULL OR amount_out_usd IS NULL)
        AND COALESCE(amount_out_usd, amount_in_usd) > 100
        AND block_timestamp >= CURRENT_DATE - 30), 2) as pct_of_single_sided_vol
FROM (
    SELECT COALESCE(amount_out_usd, amount_in_usd) as vol
    FROM BSC_FLIPSIDE.DEFI.EZ_DEX_SWAPS
    WHERE (amount_in_usd IS NULL OR amount_out_usd IS NULL)
    AND COALESCE(amount_out_usd, amount_in_usd) > 100
    AND block_timestamp >= CURRENT_DATE - 30
) swaps
CROSS JOIN (SELECT column1 as cap_usd FROM VALUES (100000), (500000), (1000000), (5000000), (10000000)) caps
WHERE vol > cap_usd
GROUP BY 1
ORDER BY 1;
```

### 6.6 Daily Volume Trend Post-Refresh

Monitor daily after refresh to spot anomalies in the new data.

```sql
-- Daily volume by chain, last 14 days — compare against pre-refresh trends
SELECT
    date_day,
    chain_name,
    SUM(quote_volume_usd) as daily_volume,
    SUM(trades) as daily_trades,
    COUNT(*) as row_count
FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS
WHERE date_day >= CURRENT_DATE - 14
GROUP BY 1, 2
ORDER BY 1 DESC, 3 DESC;
```

### 6.7 Cross-Chain Single-Sided Rate Comparison

Baseline the single-sided pricing rate across all chains to track Flipside data quality.

```sql
-- What % of swaps are single-sided (one NULL USD amount) per chain?
SELECT 'base' as chain,
    COUNT(*) as total_swaps,
    COUNT(CASE WHEN amount_in_usd IS NULL OR amount_out_usd IS NULL THEN 1 END) as single_sided,
    ROUND(100.0 * COUNT(CASE WHEN amount_in_usd IS NULL OR amount_out_usd IS NULL THEN 1 END) / COUNT(*), 2) as single_sided_pct
FROM BASE_FLIPSIDE.DEFI.EZ_DEX_SWAPS WHERE block_timestamp >= CURRENT_DATE - 7
UNION ALL
SELECT 'ethereum', COUNT(*),
    COUNT(CASE WHEN amount_in_usd IS NULL OR amount_out_usd IS NULL THEN 1 END),
    ROUND(100.0 * COUNT(CASE WHEN amount_in_usd IS NULL OR amount_out_usd IS NULL THEN 1 END) / COUNT(*), 2)
FROM ETHEREUM_FLIPSIDE.DEFI.EZ_DEX_SWAPS WHERE block_timestamp >= CURRENT_DATE - 7
UNION ALL
SELECT 'arbitrum', COUNT(*),
    COUNT(CASE WHEN amount_in_usd IS NULL OR amount_out_usd IS NULL THEN 1 END),
    ROUND(100.0 * COUNT(CASE WHEN amount_in_usd IS NULL OR amount_out_usd IS NULL THEN 1 END) / COUNT(*), 2)
FROM ARBITRUM_FLIPSIDE.DEFI.EZ_DEX_SWAPS WHERE block_timestamp >= CURRENT_DATE - 7
UNION ALL
SELECT 'bsc', COUNT(*),
    COUNT(CASE WHEN amount_in_usd IS NULL OR amount_out_usd IS NULL THEN 1 END),
    ROUND(100.0 * COUNT(CASE WHEN amount_in_usd IS NULL OR amount_out_usd IS NULL THEN 1 END) / COUNT(*), 2)
FROM BSC_FLIPSIDE.DEFI.EZ_DEX_SWAPS WHERE block_timestamp >= CURRENT_DATE - 7
UNION ALL
SELECT 'solana', COUNT(*),
    COUNT(CASE WHEN swap_from_amount_usd IS NULL OR swap_to_amount_usd IS NULL THEN 1 END),
    ROUND(100.0 * COUNT(CASE WHEN swap_from_amount_usd IS NULL OR swap_to_amount_usd IS NULL THEN 1 END) / COUNT(*), 2)
FROM SOLANA_FLIPSIDE.DEFI.EZ_DEX_SWAPS WHERE block_timestamp >= CURRENT_DATE - 7
ORDER BY 4 DESC;
```
