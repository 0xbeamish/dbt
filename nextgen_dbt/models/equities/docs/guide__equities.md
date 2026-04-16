{% docs guide__equities %}
---
huntress_guide: true
huntress_domain: equities
huntress_tags:
  - fundamentals
  - financial-statements
  - estimates
  - narratives
  - pricing
  - comps
  - sec-filings
  - xbrl
huntress_display_name: "Equities Domain Guide"
---
# Equities Domain Guide

This guide covers the equities data domain in the Artemis dbt warehouse. All canonical fact tables live under `GOLD.EQUITIES.*` and use **CIK** (SEC Central Index Key) as the primary company identifier. Per-source gold tables feed unified canonical facts through the `all/` unification pattern.

## Identity Resolution

Every equities query starts with resolving a company identifier. The chain depends on what you start with:

### Ticker to CIK (most common path)

1. **Ticker to VACOMPANYID + COMPANYID**: Query `SPGLOBAL_TRIAL.XPRESSFEED.VACOMPANY` filtering `UPPER(VATICKER) = UPPER(:ticker)` and `STATUSID = 1`. Returns `VACOMPANYID` (Visible Alpha key) and `COMPANYID` (S&P Global / Capital IQ key).
2. **COMPANYID to CIK**: Query `SPGLOBAL_TRIAL.XPRESSFEED.CIQSYMBOL` filtering `RELATEDCOMPANYID = :companyid`, `SYMBOLTYPEID = 21`, `ACTIVEFLAG = 1`. Returns `SYMBOLVALUE` as CIK.
3. **CIK to all canonical tables**: All `fact_equities_*` tables join on `CIK`.

### Key identity tables

| Table | Key Columns | Purpose |
|-------|-------------|---------|
| `dim_equity_companies` | cik, ticker, company_name | Nextgen company master dimension |
| `dim_equity_ticker_metadata` | ticker, current_ticker, valid_from, valid_to | Resolves historical ticker changes (e.g., FB -> META) |
| `VACOMPANY` | VATICKER, VACOMPANYID, COMPANYID | Visible Alpha company lookup |
| `CIQSYMBOL` | RELATEDCOMPANYID, SYMBOLVALUE (CIK) | Capital IQ symbol cross-reference |

### Cross-source join keys

```
VACOMPANY.VACOMPANYID  -> VA consensus/actuals tables
VACOMPANY.COMPANYID    -> CIQCOMPANY.COMPANYID -> CIQSYMBOL -> CIK
COMPANYID ≈ SPGLOBAL_COMPANY_ID (in GOLD tables)
CIK                   -> all fact_equities_* canonical tables
```

**Gotcha:** Some companies have multiple CIKs across filings. The canonical tables deduplicate, but if querying raw EDGAR data, filter by the most recent CIK from `dim_equity_companies`.

## Source Coverage

The equities domain ingests from six data providers, each covering different aspects:

| Source | Pipeline Path | What It Provides |
|--------|---------------|-----------------|
| **EDGAR (SEC)** | `edgar/bronze` -> `edgar/silver` -> `edgar/gold` | 10-K/10-Q XBRL financial facts, presentation trees, definition hierarchies |
| **Capital IQ (S&P Global)** | `capiq/gold` | Financial metrics (GAAP + non-GAAP), mapped to canonical metric names |
| **Visible Alpha** | `estimates/va/gold` | Consensus estimates (standardized + company-defined segments) |
| **Massive** | `price_data/massive/gold` | Daily OHLCV historical prices and intraday snapshots |
| **Cybersyn** | `narratives/cybersyn/gold` | SEC filing text sections (10-K, 10-Q, 8-K) chunked for RAG |
| **Artemis Extraction** | `artemis_extraction/gold` | Non-GAAP metrics extracted from IR pages and press releases |
| **Private Company** | `private_company/gold` | Pre-IPO financial data for ~24 companies |

## The all/ Unification Pattern

Canonical fact tables under `all/` unify data from multiple per-source gold tables into a single analyst-facing table. **Analysts should almost always query the canonical table, not the per-source gold.**

| Canonical Table | Feeds From | What It Unifies |
|----------------|------------|-----------------|
| `fact_equities_financial_metrics` | `gold_capiq_financial_metrics` + `dim_equity_vendor_translations` | Vendor financial metrics with 3-tier matching (ID-range, string, metric-mapping) |
| `fact_equities_internal_financial_metrics` | EDGAR silver chain + `gold_non_gaap_financial_metrics` + `gold_private_company_financial_metrics` | SEC XBRL facts + IR extractions + private company data with QA corrections |
| `fact_equities_estimates` | `gold_capiq_estimates` + `gold_va_estimates` via prestandardized layer | Consensus estimates with tier-based deduplication |
| `fact_equities_narratives` | `gold_capiq_transcripts` + `gold_cybersyn_sec_filings` | Earnings call transcripts + SEC filing text, chunked for RAG retrieval |

### When to go below canonical

Drop to per-source gold tables only when:
- The canonical table is missing a specific raw metric (e.g., a CapIQ-specific data item not yet mapped)
- You need source-specific metadata not carried through to canonical (e.g., CapIQ `filing_id`, EDGAR `accession_number`)
- Debugging data quality issues in a specific pipeline

## EDGAR XBRL Derivation Chain

SEC XBRL data flows through a multi-stage pipeline. Understanding the chain is critical when the canonical fact table is missing a metric or when investigating data quality:

```
BRONZE (raw ingestion)
  stg_facts              Raw XBRL facts joined with filing metadata
  stg_presentation       Presentation linkbase (report layout)
  stg_definitions        Definition linkbase (concept hierarchy)
  dim_fiscal_periods     Fiscal calendar dimension

SILVER (dedup + enrich)
  silver_facts_base      Enriched facts with fiscal period classification,
                         concept matching, and period-type tagging
  silver_facts_deduped   One authoritative value per (CIK, concept,
                         fiscal_year, fiscal_period) — keeps latest
                         accession_number per form_type
  silver_facts_final     All facts: reported + cross-concept derived

DERIVED (period calculations)
  silver_derived_ytd     YTD-to-standalone quarterly conversion
                         (e.g., 9-month YTD - 6-month YTD = Q3)
  silver_derived_q4      Q4 = FY - (Q1 + Q2 + Q3)
  silver_derived_eps     Q4 EPS from net income / weighted avg shares
  silver_artemis_calculations  Artemis custom metrics (margins, ratios)

GOLD (standardized + QA)
  fact_equities_internal_financial_metrics_prestandardized
  fact_equities_internal_financial_metrics_standardized
  fact_equities_internal_financial_metrics_post_temporal
  fact_equities_internal_financial_metrics    (final, with QA corrections
                                               and manual overrides)
  fact_equities_financial_metrics             (unified with CapIQ via
                                               vendor translations)
```

**Key rule:** Analysts should query `fact_equities_financial_metrics` for standardized metrics. Only drop to silver when investigating missing data or XBRL-specific issues.

## Financial Statements Pipeline

Financial statements follow a separate rendering pipeline from financial metrics:

| Model | Purpose |
|-------|---------|
| `gold_representative_filings` | Maps (CIK, fiscal_year, fiscal_period) to the representative accession_number |
| `gold_statement_tree` | Rendering scaffold built from the latest 10-K (for FY) and latest 10-Q (for quarters) presentation trees |
| `gold_financial_statements` | Unified IS/BS/CF with standardized line_item_keys and hierarchy |
| `fact_equities_financial_statements` | API-facing rendered statements — joins scaffold to silver_facts_final |
| `fact_equities_ratios` | Derived financial ratios (margins, returns) |
| `fact_equities_dimensional_breakdowns` | Segment and dimensional facts from XBRL axes/members |

**Duration vs Instant:** Balance sheet items are instant (point-in-time), income statement and cash flow items are duration (period). The statement pipeline handles this join logic automatically — `fact_equities_financial_statements` resolves both.

## Fiscal vs Calendar Periods

### Period types

| Value | Meaning | Notes |
|-------|---------|-------|
| `Q1`, `Q2`, `Q3`, `Q4` | Fiscal quarters | Aligned to company's fiscal year end |
| `FY` | Full fiscal year | May not align to calendar year (e.g., Apple FY ends September) |
| `LTM` | Last twelve months | Rolling calculation |
| `H2` | Second half | Rare, some CapIQ metrics |

### Fiscal year alignment

Companies have different fiscal year ends (stored in `VACOMPANY.FISCALYEARENDMONTH` and `dim_equity_companies`). Apple's FY2024 ends September 2024, while most companies end December. Always use `fiscal_year` and `fiscal_period` together — never assume calendar alignment.

### Restatement handling

When a company restates financials, EDGAR receives a new filing with updated facts. `silver_facts_deduped` keeps the **latest filing** per business fact (CIK + concept + fiscal_year + fiscal_period), preferring the most recent `accession_number`. Earlier values are discarded.

### Q4 derivation

Q4 is rarely reported directly in XBRL — it's derived as `FY - (Q1 + Q2 + Q3)` in `silver_derived_q4`. If any quarterly value is missing, Q4 cannot be derived for that metric.

## Mandatory Filters and Safety Tiers

### Always filter by company

All canonical fact tables require a company filter (CIK or ticker). Without it, queries scan billions of rows and return arbitrary data.

```sql
-- CORRECT
SELECT * FROM GOLD.EQUITIES.FACT_EQUITIES_FINANCIAL_METRICS
WHERE CIK = '0000320193' AND FISCAL_PERIOD = 'FY'
LIMIT 100;

-- WRONG (scans entire table)
SELECT * FROM GOLD.EQUITIES.FACT_EQUITIES_FINANCIAL_METRICS
LIMIT 100;
```

### Safety tiers for equities tables

| Tier | Tables | Default LIMIT |
|------|--------|---------------|
| Large (2.95B+ rows) | `gold_capiq_financial_metrics`, `fact_equities_financial_metrics`, `fact_equities_internal_financial_metrics` | 10K, always filter by CIK + FISCAL_PERIOD |
| Medium | `fact_equities_financial_statements`, `fact_equities_narratives`, silver tables | 100K, filter by CIK |
| Small | `fact_equities_comps_curated`, dimension tables, price snapshots | No LIMIT required |

### Required WHERE patterns

| Table Group | Required Filters |
|------------|-----------------|
| Financial metrics | CIK + FISCAL_PERIOD (Q1-Q4 or FY) |
| Estimates | CIK + FISCAL_PERIOD |
| Narratives | CIK + EVENT_DATE range or FISCAL_PERIOD |
| Pricing | TICKER + DATE range |
| Comps | TICKER + latest RUN_ID (`WHERE RUN_ID = (SELECT MAX(RUN_ID) ...)`) |

## Comparable Companies (Comps)

The comps pipeline provides pre-curated comparable company sets for ~338 subject companies:

- `fact_equities_comps_curated` — comp selection per (ticker, segment) with ranking scores and inclusion rationale
- `fact_equities_comps_aligned_metrics` — aligned operating KPIs across comps with CapIQ metric mappings in JSON

**Always filter by latest RUN_ID** — the pipeline generates new runs periodically, and only the latest is current.

## Estimates and Consensus Data

Estimates come from two sources unified in `fact_equities_estimates`:

- **Capital IQ estimates** — standardized consensus from sell-side analysts
- **Visible Alpha estimates** — both standardized (SD) and company-defined (CD) segment estimates

### Key estimate concepts

- **Standardized (SD)**: Common metrics (revenue, EPS, EBITDA) with consistent parameter names across companies
- **Company-defined (CD)**: Company-specific KPIs (e.g., iPhone units, AWS revenue) with per-company parameter names
- **CD-to-SD mapping**: `VACDSDMAPPING` bridges company-defined parameters to standardized equivalents
- **Tier-based dedup**: When both CapIQ and VA provide the same metric, tier priority resolves conflicts (lower tier wins, then higher analyst count)

### Beat/miss analysis

Join `VAACTUALSSDLATEST` (actual results) to `VACONSENSUSSDLATEST` (consensus at time of reporting) on `(VACOMPANYID, PARAMETERID, PERIOD)` to compute beat/miss vs. mean or median.

## Data Quality Caveats

1. **Manual overrides exist**: QA corrections (`EQUITIES_FINANCIAL_DATA_QA_CORRECTIONS`) and metric overrides (`metric_override_seed`) can adjust or replace computed values. The `fact_equities_internal_financial_metrics` pipeline applies these automatically.
2. **Value type classification**: Metrics are tagged as `pre-ipo` (before IPO date), `actual` (within reported fiscal range), or `outlook` (after latest reported period) based on `EQUITIES_TICKER_FISCAL_BOUNDS`.
3. **Historical ticker changes**: Some companies have changed tickers (FB -> META). `dim_equity_ticker_metadata` tracks `valid_from`/`valid_to` date ranges. The pricing pipeline resolves this via FIGI-based deduplication.
4. **Private company data**: ~24 pre-IPO companies have limited financial data via the `private_company` pipeline. Coverage is sparse compared to public companies.
5. **Narrative text quality**: Cybersyn SEC filing text quality varies by filing format — some older filings have poor HTML-to-text extraction. CapIQ transcripts are generally cleaner.
6. **Non-GAAP metrics**: Artemis-extracted non-GAAP metrics (from IR pages) may not perfectly match company-reported figures due to extraction methodology.

## Key Dimension Tables

| Table | Purpose | Key Columns |
|-------|---------|-------------|
| `dim_equity_companies` | Company master | cik, ticker, company_name, sector, industry |
| `dim_equity_metrics` | Canonical metric catalog | metric_key, metric_description, statement_type |
| `dim_equity_vendor_translations` | Maps vendor metrics to canonical | vendor_metric, artemis_metric, data_source |
| `dim_equity_ticker_metadata` | Historical ticker resolution | ticker, current_ticker, valid_from, valid_to |
| `dim_equity_financial_statements` | Financial statement line items | line_item_key, statement_type, section |
| `dim_equity_metric_mappings` | Consolidated metric mapping | source_metric, target_metric, match_method |
| `dim_equity_metric_priorities_by_ticker` | Per-ticker metric dedup priorities | ticker, metric, priority_rank |
{% enddocs %}
