# Stablecoin Geographic Intelligence Framework

**Status**: Draft v0.1
**Last Updated**: 2025-02-05
**Workstream**: geo-analysis
**Primary Stakeholders**: Bloomberg, Visa, Stripe, Bain, McKinsey
**Sprint Timeline**: 2 weeks (Bloomberg/Tether deliverable)

---

## 1. Goal Statement & Scope

### Mission
Build an institution-grade stablecoin geographic intelligence framework that answers recurring institutional questions about cross-border flows, regional adoption, and market opportunity—designed for productionization, not one-off analysis.

### Core Questions This Framework Answers

| Category | Question | Priority |
|----------|----------|----------|
| **Cross-Border Flows** | Which country corridors dominate stablecoin transfers? | P0 |
| **Cross-Border Flows** | What share of activity is cross-border vs domestic? | P0 |
| **Geographic Distribution** | What % of stablecoin users are in each country/region? | P0 |
| **Regional Patterns** | How does stablecoin preference (USDT/USDC) vary by geography? | P0 |
| **Regional Patterns** | Where is Tether stronger—emerging markets vs US/Europe? | P0 |
| **Market Opportunity** | Which markets have highest expansion potential? | P1 |
| **Remittance TAM** | What's the US remittance TAM and stablecoin penetration? | P1 |

### Explicit Scope

**In Scope (v1)**:
- Chains: Solana, Ethereum, Tron, Base, Celo
- Stablecoins: USDT, USDC, PYUSD
- Time range: 2020-01-01 to present (10-year Tether chart requires extension)
- Geo granularity: Country-level (ISO 3166-1 alpha-2)
- Metrics: Volume, transaction count, unique addresses

**Out of Scope (v1)**:
- Sub-country regional analysis (state/province)
- Non-stablecoin crypto flows
- Real-time streaming analytics
- Individual wallet-level attribution
- Chains not listed above (Polygon, Arbitrum, etc. deferred to v2)

### What This Is NOT
- **Not a compliance/AML tool**: We do not claim to identify illicit flows
- **Not wallet-level deanonymization**: We report aggregate country patterns
- **Not ground truth**: We report labeled address activity with explicit coverage caveats

---

## 2. Success Criteria

### v1: 2-Week Sprint (Bloomberg/Tether Deliverable)

| Deliverable | Acceptance Criteria | Confidence Tier |
|-------------|---------------------|-----------------|
| 10-year USDT circulation chart | Monthly granularity, all chains, sourced from on-chain supply | High |
| Geographic distribution of Tether usage | Top 20 countries by labeled transfer volume, with coverage % | Medium |
| Emerging markets vs US/Europe comparison | Clear USDT/USDC split by region grouping, statistical test if sample allows | Medium |
| Top 10 cross-border corridors | By volume and tx count, excluding self-transfers | Medium |
| Cross-border vs domestic split | Global and by top 10 countries | Medium |
| US remittance TAM estimate | External TAM + our estimated stablecoin share with confidence interval | Low-Medium |
| Stablecoin use case breakdown | P2P transfers, exchange deposits, merchant payments (if distinguishable) | Low |

**Sprint Definition of Done**:
- [ ] All queries reproducible via dbt models or documented SQL
- [ ] Coverage ratios calculated and disclosed for every geo metric
- [ ] Methodology doc reviewed by at least one internal stakeholder
- [ ] Confidence tier assigned to every published number
- [ ] Caveat language drafted for external publication

### v2: Production (Post-Sprint)

| Capability | Description |
|------------|-------------|
| Automated refresh | Weekly/monthly dbt jobs updating all geo marts |
| Additional chains | Polygon, Arbitrum, Avalanche, BSC |
| Historical backfill | Pre-2020 where data exists |
| Exchange flow separation | Distinct CEX deposit/withdrawal vs P2P flows |
| API exposure | Geo metrics available via artemis-data-svc |
| Dashboard | Interactive geo explorer in artemis-dashboard-frontend |
| Confidence scoring | Per-address and per-country confidence scores |

---

## 3. Metric Dictionary

### 3.1 Volume Metrics

#### `cross_border_volume_usd`
**Definition**: Total USD-equivalent value of stablecoin transfers where the sending address's labeled country differs from the receiving address's labeled country.

**Formula**:
```sql
SUM(
  CASE
    WHEN sender.country IS NOT NULL
     AND receiver.country IS NOT NULL
     AND sender.country <> receiver.country
    THEN amount_usd
    ELSE 0
  END
)
```

**Exclusions**:
- Self-transfers (from_address = to_address)
- Transfers where either party is unlabeled (counted separately as `unlabeled_volume_usd`)
- Known bridge contracts (flagged via `dim_contract_labels`)
- Internal exchange reshuffling (same exchange, different hot wallets)

**Grain**: Daily, aggregated to weekly/monthly for reporting

**Confidence**: Medium—dependent on geo label coverage

---

#### `domestic_volume_usd`
**Definition**: Total USD-equivalent value of stablecoin transfers where both sender and receiver are labeled to the same country.

**Formula**:
```sql
SUM(
  CASE
    WHEN sender.country IS NOT NULL
     AND receiver.country IS NOT NULL
     AND sender.country = receiver.country
    THEN amount_usd
    ELSE 0
  END
)
```

**Exclusions**: Same as `cross_border_volume_usd`

---

#### `unlabeled_volume_usd`
**Definition**: Total USD-equivalent value of transfers where at least one party lacks a country label.

**Formula**:
```sql
SUM(
  CASE
    WHEN sender.country IS NULL OR receiver.country IS NULL
    THEN amount_usd
    ELSE 0
  END
)
```

**Purpose**: Transparency metric—never hidden. Always reported alongside labeled metrics.

---

#### `total_transfer_volume_usd`
**Definition**: Sum of all stablecoin transfer value, regardless of labeling status.

**Formula**:
```sql
SUM(amount_usd)
```

**Note**: This is the denominator for coverage calculations.

---

### 3.2 Transaction Count Metrics

#### `cross_border_tx_count`
**Definition**: Count of distinct transfer transactions where sender and receiver countries differ (both labeled).

**Formula**:
```sql
COUNT(DISTINCT
  CASE
    WHEN sender.country IS NOT NULL
     AND receiver.country IS NOT NULL
     AND sender.country <> receiver.country
    THEN tx_hash
  END
)
```

---

#### `domestic_tx_count`
**Definition**: Count of distinct transfer transactions where sender and receiver are in the same labeled country.

---

#### `unlabeled_tx_count`
**Definition**: Count of transactions where at least one party is unlabeled.

---

### 3.3 Address/User Metrics

#### `active_senders_by_country`
**Definition**: Count of distinct addresses that initiated at least one stablecoin transfer in the period, grouped by their labeled country.

**Formula**:
```sql
COUNT(DISTINCT from_address)
WHERE sender.country = {country}
  AND block_timestamp BETWEEN {start_date} AND {end_date}
```

**Note**: An address active in multiple periods is counted once per period.

---

#### `active_receivers_by_country`
**Definition**: Count of distinct addresses that received at least one stablecoin transfer in the period, grouped by their labeled country.

---

#### `unique_participants_by_country`
**Definition**: Union of active senders and receivers (deduplicated).

**Formula**:
```sql
COUNT(DISTINCT address)
WHERE address IN (senders UNION receivers)
  AND country = {country}
```

---

### 3.4 Share & Distribution Metrics

#### `country_share_of_labeled_volume`
**Definition**: A country's share of total labeled transfer volume (cross-border + domestic).

**Formula**:
```sql
country_total_volume_usd / SUM(all_labeled_volume_usd)
```

**Critical Note**: This is share of *labeled* activity, not global activity. Always report with coverage context.

---

#### `country_share_of_global_activity` (Estimated)
**Definition**: Estimated share of all stablecoin activity attributable to a country.

**Formula**:
```sql
country_labeled_volume_usd / (total_volume_usd * geo_coverage_ratio)
```

**Confidence**: Low—requires assumption that unlabeled addresses have similar geographic distribution to labeled ones. This assumption should be explicitly stated.

---

#### `stablecoin_mix_by_country`
**Definition**: Percentage breakdown of transfer volume by stablecoin type within a country.

**Formula**:
```sql
SUM(volume_usd WHERE stablecoin = 'USDT') / SUM(volume_usd) AS usdt_share,
SUM(volume_usd WHERE stablecoin = 'USDC') / SUM(volume_usd) AS usdc_share,
SUM(volume_usd WHERE stablecoin = 'PYUSD') / SUM(volume_usd) AS pyusd_share
```

**Grain**: By country, by period

---

### 3.5 Transaction Size Metrics

#### `median_tx_size_usd_by_country`
**Definition**: Median transfer amount in USD for transfers involving a given country (as sender or receiver).

**Formula**:
```sql
MEDIAN(amount_usd)
WHERE sender.country = {country} OR receiver.country = {country}
```

---

#### `p90_tx_size_usd_by_country`
**Definition**: 90th percentile transfer amount—captures "typical large" transactions.

---

#### `median_tx_size_usd_by_corridor`
**Definition**: Median transfer amount for a specific country pair (e.g., US→Mexico).

---

### 3.6 Corridor-Specific Metrics

#### `corridor_volume_usd`
**Definition**: Total USD volume flowing from Country A to Country B.

**Note**: Corridors are directional. US→Mexico ≠ Mexico→US.

---

#### `corridor_tx_count`
**Definition**: Number of transactions in a corridor.

---

#### `corridor_unique_senders`
**Definition**: Distinct addresses sending from Country A to Country B.

---

#### `corridor_unique_receivers`
**Definition**: Distinct addresses receiving in Country B from Country A.

---

### 3.7 Coverage & Confidence Metrics

#### `geo_coverage_ratio_volume`
**Definition**: Share of total transfer volume where both sender and receiver have country labels.

**Formula**:
```sql
labeled_volume_usd / total_volume_usd
```

**Target**: >30% for publication-grade insights

---

#### `geo_coverage_ratio_tx_count`
**Definition**: Share of total transactions where both parties are labeled.

---

#### `geo_coverage_ratio_addresses`
**Definition**: Share of unique active addresses that have country labels.

**Formula**:
```sql
COUNT(DISTINCT labeled_addresses) / COUNT(DISTINCT all_active_addresses)
```

---

## 4. Methodology Guardrails & Exclusions

### 4.1 Exclusion Rules

| Exclusion | Rationale | Implementation |
|-----------|-----------|----------------|
| **Self-transfers** | Not economic activity | `WHERE from_address <> to_address` |
| **Bridge contracts** | Artificial corridor inflation | Join to `dim_contract_labels` WHERE `label_type = 'bridge'` |
| **Internal exchange shuffling** | Not user activity | Same exchange entity on both sides (requires exchange wallet mapping) |
| **Dust transactions** | Noise, spam | `WHERE amount_usd >= 1.00` (configurable threshold) |
| **Known wash patterns** | Artificial volume | Round-trip within short window to same address (flag, don't auto-exclude) |

### 4.2 Handling Unlabeled/Null Countries

**Principle**: Never hide unlabeled data. Always report it separately.

| Scenario | Treatment |
|----------|-----------|
| Sender unlabeled, receiver labeled | Count in `unlabeled_volume_usd`; attribute to receiver country in "inbound unknown" bucket |
| Sender labeled, receiver unlabeled | Count in `unlabeled_volume_usd`; attribute to sender country in "outbound unknown" bucket |
| Both unlabeled | Count in `fully_unlabeled_volume_usd`; no country attribution |
| Both labeled, same country | Count as `domestic_volume_usd` |
| Both labeled, different countries | Count as `cross_border_volume_usd` |

### 4.3 USD Normalization

**Problem**: Raw `SUM(amount)` across stablecoins is not comparable (different decimals, slight depegs).

**Solution**:
```sql
amount_usd = amount_raw * price_usd_at_transfer_time
```

**For stablecoins**: Use 1.00 USD as default, but flag periods of significant depeg (>2%) for sensitivity analysis.

**Implementation**:
- Add `amount_usd` column to all transfer fact tables
- For USDT/USDC/PYUSD, use 1.00 unless depeg detected
- Join to `dim_stablecoin_prices` for depeg periods

### 4.4 Outlier Handling

| Pattern | Detection | Treatment |
|---------|-----------|-----------|
| Single tx >$100M | Flag for manual review | Include in totals, exclude from median/p90 |
| Address with >1000 tx/day | Likely bot/contract | Flag, compute metrics with and without |
| Same corridor >50% of country's volume | Concentration risk | Report separately, investigate |

### 4.5 Time Zone Handling

All timestamps normalized to **UTC**. Daily/weekly/monthly boundaries defined in UTC.

---

## 5. Geo Confidence Framework

### 5.1 Coverage Ratio Requirements

| Coverage Level | Volume Coverage | Publication Guidance |
|----------------|-----------------|---------------------|
| **High** | ≥50% | Can make strong directional claims |
| **Medium** | 30-50% | Can report with caveats |
| **Low** | 10-30% | Indicative only, heavy caveats |
| **Insufficient** | <10% | Do not publish country-specific claims |

### 5.2 Confidence Tiers

Every published metric receives a confidence tier:

| Tier | Criteria | Example |
|------|----------|---------|
| **Tier 1: High** | Direct measurement, high coverage, reproducible | Total USDT supply on-chain |
| **Tier 2: Medium** | Sampled measurement, medium coverage, clear methodology | Top 10 corridors by labeled volume |
| **Tier 3: Low** | Estimated/inferred, low coverage, assumptions stated | "X% of global stablecoin activity is cross-border" |
| **Tier 4: Directional** | Qualitative signal, insufficient for precise claims | "Emerging markets show higher USDT preference" |

### 5.3 Publication-Grade Caveat Language

**Standard Disclosure (include in all external materials)**:
> Geographic attribution is based on labeled address data covering approximately [X]% of total transfer volume. Results reflect activity among labeled addresses and may not be representative of all stablecoin activity. Country labels are derived from [QuickNode model / describe source] and have not been independently verified.

**For Low-Confidence Metrics**:
> This estimate is directional and based on [X]% coverage. The true value may differ significantly. We recommend treating this as indicative of relative patterns rather than absolute magnitudes.

**For Corridor Analysis**:
> Cross-border corridor volumes reflect transfers between addresses labeled to different countries. This does not confirm the physical location of transacting parties, nor does it distinguish remittances from other payment types.

### 5.4 What We Can vs Cannot Claim

| Claim Type | Can Say | Cannot Say |
|------------|---------|------------|
| **Corridor ranking** | "US→Mexico is among the top 5 labeled corridors by volume" | "US→Mexico is the #1 remittance corridor" |
| **Regional preference** | "USDT accounts for X% of labeled volume in Asia-Pacific" | "Asians prefer USDT over USDC" |
| **Growth trends** | "Labeled cross-border volume grew X% YoY" | "Cross-border payments grew X%" (implies total) |
| **Market size** | "We observe $X in labeled stablecoin transfers" | "The stablecoin market is $X" |

---

## 6. DBT Architecture

### 6.1 Layer Structure

```
┌─────────────────────────────────────────────────────────────┐
│                         MARTS                                │
│  ┌─────────────────┐  ┌─────────────────┐  ┌──────────────┐ │
│  │ mart_geo_       │  │ mart_geo_       │  │ mart_geo_    │ │
│  │ corridors       │  │ country_adoption│  │ stablecoin_  │ │
│  │                 │  │                 │  │ mix          │ │
│  └────────┬────────┘  └────────┬────────┘  └──────┬───────┘ │
│           │                    │                   │         │
├───────────┼────────────────────┼───────────────────┼─────────┤
│           │           INTERMEDIATE                 │         │
│  ┌────────┴────────────────────┴───────────────────┴───────┐ │
│  │              int_stablecoin_transfers_geo               │ │
│  │  (union of all chains, joined to geo labels)            │ │
│  └────────┬────────────────────┬───────────────────────────┘ │
│           │                    │                             │
├───────────┼────────────────────┼─────────────────────────────┤
│           │              STAGING                             │
│  ┌────────┴────────┐  ┌────────┴────────┐  ┌──────────────┐ │
│  │ stg_solana_     │  │ stg_ethereum_   │  │ stg_tron_    │ │
│  │ stablecoin_     │  │ stablecoin_     │  │ stablecoin_  │ │
│  │ transfers       │  │ transfers       │  │ transfers    │ │
│  └─────────────────┘  └─────────────────┘  └──────────────┘ │
│  ┌─────────────────┐  ┌─────────────────┐                   │
│  │ stg_base_       │  │ stg_celo_       │                   │
│  │ stablecoin_     │  │ stablecoin_     │                   │
│  │ transfers       │  │ transfers       │                   │
│  └─────────────────┘  └─────────────────┘                   │
│                                                              │
│  ┌─────────────────────────────────────────────────────────┐ │
│  │                  stg_dim_geo_labels                     │ │
│  │  (cleaned, deduplicated QuickNode model)                │ │
│  └─────────────────────────────────────────────────────────┘ │
└──────────────────────────────────────────────────────────────┘
```

### 6.2 Model Specifications

#### `stg_dim_geo_labels`
**Source**: `pc_dbt_db.prod.dim_quicknode_model`
**Purpose**: Clean, deduplicated address-to-country mapping
**Columns**:
- `address` (PK)
- `chain`
- `country_code` (ISO 3166-1 alpha-2)
- `country_name`
- `region` (continent/macro-region)
- `label_confidence` (if available from source)
- `last_updated_at`

**Logic**:
- Deduplicate addresses (take most recent if multiple entries)
- Standardize country codes to ISO format
- Add region mapping (e.g., US → North America, NG → Africa)

---

#### `stg_{chain}_stablecoin_transfers`
**Source**: `pc_dbt_db.prod.fact_{chain}_stablecoin_transfers`
**Purpose**: Standardized transfer fact with consistent schema across chains
**Columns**:
- `transfer_id` (surrogate key: chain + tx_hash + log_index)
- `chain`
- `block_timestamp`
- `block_date`
- `tx_hash`
- `from_address`
- `to_address`
- `stablecoin_symbol` (USDT, USDC, PYUSD)
- `amount_raw`
- `amount_usd`
- `is_self_transfer` (boolean)

**Logic**:
- Filter to USDT, USDC, PYUSD only
- Calculate `amount_usd` (use 1.00 for stablecoins)
- Flag self-transfers
- Exclude dust (<$1)

---

#### `int_stablecoin_transfers_geo`
**Purpose**: Unified transfer table with geo attribution
**Columns**:
- All columns from staging
- `sender_country_code`
- `sender_country_name`
- `sender_region`
- `receiver_country_code`
- `receiver_country_name`
- `receiver_region`
- `transfer_type` (cross_border, domestic, sender_unlabeled, receiver_unlabeled, fully_unlabeled)
- `corridor` (sender_country → receiver_country, or NULL)

**Logic**:
```sql
SELECT
    t.*,
    sg.country_code AS sender_country_code,
    sg.country_name AS sender_country_name,
    sg.region AS sender_region,
    rg.country_code AS receiver_country_code,
    rg.country_name AS receiver_country_name,
    rg.region AS receiver_region,
    CASE
        WHEN sg.country_code IS NULL AND rg.country_code IS NULL THEN 'fully_unlabeled'
        WHEN sg.country_code IS NULL THEN 'sender_unlabeled'
        WHEN rg.country_code IS NULL THEN 'receiver_unlabeled'
        WHEN sg.country_code = rg.country_code THEN 'domestic'
        ELSE 'cross_border'
    END AS transfer_type,
    CASE
        WHEN sg.country_code IS NOT NULL AND rg.country_code IS NOT NULL
             AND sg.country_code <> rg.country_code
        THEN sg.country_code || ' → ' || rg.country_code
    END AS corridor
FROM {{ ref('stg_solana_stablecoin_transfers') }} t
LEFT JOIN {{ ref('stg_dim_geo_labels') }} sg
    ON t.from_address = sg.address AND sg.chain = 'solana'
LEFT JOIN {{ ref('stg_dim_geo_labels') }} rg
    ON t.to_address = rg.address AND rg.chain = 'solana'

UNION ALL
-- Repeat for each chain...
```

---

#### `mart_geo_corridors`
**Purpose**: Aggregated corridor metrics at weekly/monthly grain
**Grain**: corridor + stablecoin + period
**Columns**:
- `period_start` (date)
- `period_type` (weekly, monthly)
- `sender_country_code`
- `sender_country_name`
- `sender_region`
- `receiver_country_code`
- `receiver_country_name`
- `receiver_region`
- `corridor`
- `stablecoin_symbol`
- `chain`
- `volume_usd`
- `tx_count`
- `unique_senders`
- `unique_receivers`
- `median_tx_size_usd`
- `p90_tx_size_usd`
- `corridor_rank_by_volume` (within period)

---

#### `mart_geo_country_adoption`
**Purpose**: Country-level adoption and activity metrics
**Grain**: country + stablecoin + period
**Columns**:
- `period_start`
- `period_type`
- `country_code`
- `country_name`
- `region`
- `stablecoin_symbol`
- `chain`
- `total_volume_usd`
- `cross_border_volume_usd`
- `domestic_volume_usd`
- `inbound_volume_usd`
- `outbound_volume_usd`
- `tx_count`
- `unique_senders`
- `unique_receivers`
- `unique_participants`
- `median_tx_size_usd`
- `share_of_labeled_volume`
- `country_rank_by_volume`

---

#### `mart_geo_coverage`
**Purpose**: Coverage and confidence metrics for transparency
**Grain**: chain + period
**Columns**:
- `period_start`
- `period_type`
- `chain`
- `total_volume_usd`
- `labeled_volume_usd`
- `unlabeled_volume_usd`
- `coverage_ratio_volume`
- `total_tx_count`
- `labeled_tx_count`
- `coverage_ratio_tx`
- `total_unique_addresses`
- `labeled_unique_addresses`
- `coverage_ratio_addresses`
- `confidence_tier` (derived from coverage_ratio_volume)

---

### 6.3 Incremental Strategy

**Daily incremental** for all models:
- Partition by `block_date`
- Incremental predicate: `block_date >= current_date - interval '3 days'`
- Full refresh monthly for data quality

### 6.4 Multi-Chain Union Strategy

Use dbt `UNION ALL` macro with chain identifier:
```sql
{% set chains = ['solana', 'ethereum', 'tron', 'base', 'celo'] %}

{% for chain in chains %}
SELECT
    '{{ chain }}' AS chain,
    *
FROM {{ ref('stg_' ~ chain ~ '_stablecoin_transfers') }}
{% if not loop.last %}UNION ALL{% endif %}
{% endfor %}
```

---

## 7. SQL Approach Upgrades

### 7.1 Current Issues & Fixes

| Issue | Current Approach | Upgraded Approach |
|-------|------------------|-------------------|
| Raw SUM(amount) not comparable | `SUM(amount)` | `SUM(amount_usd)` with standardized decimals |
| No coverage context | Omitted | Always compute `labeled_volume / total_volume` |
| Self-transfers included | No filter | `WHERE from_address <> to_address` |
| Hardcoded date ranges | `BETWEEN '2025-01-01' AND '2025-12-31'` | Parameterized via dbt variables |
| No confidence context | Omitted | Add `confidence_tier` based on coverage |
| Top-N not reproducible | Ad-hoc Python | Windowed `ROW_NUMBER()` in SQL |

### 7.2 Standardized Query Template

```sql
-- Corridor analysis template with all guardrails
WITH transfer_base AS (
    SELECT
        t.block_date,
        t.stablecoin_symbol,
        t.chain,
        t.amount_usd,
        t.tx_hash,
        t.from_address,
        t.to_address,
        sg.country_code AS sender_country,
        rg.country_code AS receiver_country
    FROM {{ ref('stg_' ~ chain ~ '_stablecoin_transfers') }} t
    LEFT JOIN {{ ref('stg_dim_geo_labels') }} sg
        ON t.from_address = sg.address AND sg.chain = t.chain
    LEFT JOIN {{ ref('stg_dim_geo_labels') }} rg
        ON t.to_address = rg.address AND rg.chain = t.chain
    WHERE t.block_date BETWEEN {{ var('start_date') }} AND {{ var('end_date') }}
      AND t.from_address <> t.to_address  -- Exclude self-transfers
      AND t.amount_usd >= 1.00            -- Exclude dust
),

coverage AS (
    SELECT
        SUM(amount_usd) AS total_volume,
        SUM(CASE WHEN sender_country IS NOT NULL AND receiver_country IS NOT NULL
            THEN amount_usd ELSE 0 END) AS labeled_volume,
        labeled_volume / NULLIF(total_volume, 0) AS coverage_ratio
    FROM transfer_base
),

corridor_metrics AS (
    SELECT
        sender_country,
        receiver_country,
        sender_country || ' → ' || receiver_country AS corridor,
        stablecoin_symbol,
        chain,
        SUM(amount_usd) AS volume_usd,
        COUNT(DISTINCT tx_hash) AS tx_count,
        COUNT(DISTINCT from_address) AS unique_senders,
        COUNT(DISTINCT to_address) AS unique_receivers,
        MEDIAN(amount_usd) AS median_tx_size,
        PERCENTILE_CONT(0.9) WITHIN GROUP (ORDER BY amount_usd) AS p90_tx_size
    FROM transfer_base
    WHERE sender_country IS NOT NULL
      AND receiver_country IS NOT NULL
      AND sender_country <> receiver_country  -- Cross-border only
    GROUP BY 1, 2, 3, 4, 5
),

ranked AS (
    SELECT
        *,
        ROW_NUMBER() OVER (
            PARTITION BY chain
            ORDER BY volume_usd DESC
        ) AS corridor_rank
    FROM corridor_metrics
)

SELECT
    r.*,
    c.coverage_ratio,
    CASE
        WHEN c.coverage_ratio >= 0.50 THEN 'High'
        WHEN c.coverage_ratio >= 0.30 THEN 'Medium'
        WHEN c.coverage_ratio >= 0.10 THEN 'Low'
        ELSE 'Insufficient'
    END AS confidence_tier
FROM ranked r
CROSS JOIN coverage c
WHERE corridor_rank <= {{ var('top_n', 15) }}
ORDER BY chain, corridor_rank;
```

### 7.3 Parameterization

Use dbt variables for flexibility:
```yaml
# dbt_project.yml
vars:
  geo_analysis:
    start_date: '2024-01-01'
    end_date: '2025-12-31'
    top_n_corridors: 15
    top_n_countries: 20
    dust_threshold_usd: 1.00
    min_coverage_for_publication: 0.10
```

---

## 8. Bloomberg/Tether Deliverable Plan

### 8.1 Prioritized Outputs

#### Quick Wins (Days 1-5)

| # | Output | Data Source | Confidence | Est. Effort |
|---|--------|-------------|------------|-------------|
| 1 | **10-year USDT circulation chart** | On-chain supply (not transfer-based) | High | Low |
| 2 | **Top 20 countries by labeled volume** | `int_stablecoin_transfers_geo` | Medium | Medium |
| 3 | **USDT vs USDC share by region** | `mart_geo_country_adoption` | Medium | Medium |
| 4 | **Cross-border vs domestic split** | `mart_geo_country_adoption` | Medium | Low |
| 5 | **Top 10 corridors (all chains)** | `mart_geo_corridors` | Medium | Medium |

#### Deeper Follow-ups (Days 6-10)

| # | Output | Data Source | Confidence | Est. Effort |
|---|--------|-------------|------------|-------------|
| 6 | **Emerging markets vs US/Europe** | Aggregated by region groupings | Medium | Medium |
| 7 | **US remittance TAM estimate** | External data + our labeled share | Low-Medium | High |
| 8 | **Tether use case breakdown** | Transfer pattern analysis | Low | High |
| 9 | **Exchange vs P2P volume split** | Requires exchange wallet labels | Low | High |
| 10 | **Monthly trend charts (2020-2025)** | All marts | Medium | Medium |

### 8.2 Specific Chart/Table Specs

#### Chart 1: USDT Circulation Over Time
- **Type**: Line chart
- **X-axis**: Month (2015-2025)
- **Y-axis**: USDT supply in billions USD
- **Series**: By chain (Ethereum, Tron, Solana, other)
- **Source**: On-chain supply data (not transfer volume)
- **Confidence**: High

#### Chart 2: Geographic Distribution of Stablecoin Activity
- **Type**: Choropleth map + bar chart
- **Metric**: Share of labeled transfer volume by country
- **Top N**: 20 countries
- **Disclosure**: "Based on X% labeled coverage"
- **Confidence**: Medium

#### Chart 3: USDT vs USDC by Region
- **Type**: Stacked bar chart
- **X-axis**: Region (North America, Europe, Asia-Pacific, Latin America, Africa, Middle East)
- **Y-axis**: % of regional volume
- **Series**: USDT, USDC, PYUSD, Other
- **Confidence**: Medium

#### Chart 4: Top Cross-Border Corridors
- **Type**: Sankey diagram or ranked bar chart
- **Metric**: Volume USD, with tx count annotation
- **Top N**: 10-15 corridors
- **Disclosure**: Coverage ratio per corridor
- **Confidence**: Medium

#### Table 1: Country-Level Metrics Summary
| Country | Volume ($B) | % Cross-Border | Dominant Stablecoin | Median Tx Size | Coverage |
|---------|-------------|----------------|---------------------|----------------|----------|

#### Table 2: Corridor Deep Dive
| Corridor | Volume ($B) | Tx Count | Unique Senders | Median Tx | YoY Growth |
|----------|-------------|----------|----------------|-----------|------------|

### 8.3 What We Can Say Confidently vs Directionally

#### Confident Statements (Tier 1-2)
- "USDT supply on Tron has grown from $X to $Y over 10 years"
- "Among labeled addresses, the US→Mexico corridor is in the top 5 by volume"
- "USDT accounts for X% of labeled stablecoin volume on Tron"
- "Cross-border transfers represent X% of labeled activity globally"

#### Directional Statements (Tier 3-4)
- "Emerging markets appear to show stronger USDT preference relative to developed markets"
- "Stablecoin activity patterns suggest significant P2P remittance-like behavior"
- "Our data is consistent with the hypothesis that Tether is stronger outside US/Europe"

#### Cannot Say (Without Additional Data)
- "X% of all stablecoin activity is cross-border" (requires full coverage)
- "Stablecoins capture X% of the remittance market" (requires ground truth)
- "Users in Country X prefer USDT" (addresses ≠ users)

### 8.4 Risk Register

| Risk | Mitigation |
|------|------------|
| Low geo coverage undercuts findings | Report coverage alongside every metric; focus on relative patterns |
| QuickNode labels have unknown accuracy | Disclose methodology; compare to known benchmarks where possible |
| Self-selection bias in labeled addresses | Acknowledge limitation; labeled addresses may skew toward certain behaviors |
| Bridge/exchange volume dominates | Separate analysis with/without exchange flows |
| Results don't match client expectations | Focus on what data supports, not what clients want to hear |

---

## 9. Open Questions & Decisions Needed

| Question | Options | Recommendation | Decision |
|----------|---------|----------------|----------|
| How to handle multi-chain addresses? | (a) Treat as separate, (b) Unify | (a) Treat as separate—safer | TBD |
| Minimum coverage for publication? | 10%, 20%, 30% | 10% for directional, 30% for confident | TBD |
| Include exchange-to-exchange flows? | Yes, No, Separate | Separate analysis | TBD |
| Region groupings | UN regions, Custom | Custom (US/Europe vs Emerging) | TBD |
| Dust threshold | $0.01, $1, $10 | $1.00 | TBD |
| Historical backfill priority | Pre-2020, Post-2020 only | Post-2020 for v1, backfill v2 | TBD |

---

## 10. Appendix

### A. Country-to-Region Mapping (Proposed)

| Region | Countries (sample) |
|--------|-------------------|
| North America | US, CA, MX |
| Europe | GB, DE, FR, CH, ... |
| Asia-Pacific | CN, JP, KR, SG, IN, ID, VN, PH, ... |
| Latin America | BR, AR, CO, CL, PE, ... |
| Africa | NG, KE, ZA, GH, ... |
| Middle East | AE, SA, TR, IL, ... |

### B. Stablecoin Contract Addresses (for reference)

To be populated from existing `dim_stablecoins` or equivalent.

### C. Known Exchange Wallet Labels

To be populated from `dim_contract_labels` or equivalent for exchange flow separation.

### D. QuickNode Model Coverage Statistics

To be populated after initial coverage analysis queries.

---

## Changelog

| Date | Author | Change |
|------|--------|--------|
| 2025-02-05 | Claude | Initial draft |

