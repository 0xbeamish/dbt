Catalog version: 2026-03-15

## Table Inventory

| FQN | Database | Rows | Tier | Description |
|-----|----------|------|------|-------------|
| GOLD.CAPIQ.GOLD_CAPIQ_FINANCIAL_METRICS | GOLD | ~2.95B | Large | Historical financials (GAAP + non-GAAP) |
| GOLD.EQUITIES.FACT_EQUITIES_NARRATIVES | GOLD | ~22.4M | Medium | Earnings transcripts, press releases |
| SPGLOBAL_TRIAL.XPRESSFEED.VACONSENSUSSDLATEST | SPGLOBAL_TRIAL | ~111M | Medium | Standardized consensus estimates |
| SPGLOBAL_TRIAL.XPRESSFEED.VACONSENSUSCDLATEST | SPGLOBAL_TRIAL | ~77M | Medium | Company-defined segment estimates |
| SPGLOBAL_TRIAL.XPRESSFEED.VAACTUALSSDLATEST | SPGLOBAL_TRIAL | ~74M | Medium | Standardized actuals (beat/miss) |
| SPGLOBAL_TRIAL.XPRESSFEED.VACOMPANY | SPGLOBAL_TRIAL | ~10.8K | Small | Company lookup (ticker -> IDs) |
| SPGLOBAL_TRIAL.XPRESSFEED.VAMETASD | SPGLOBAL_TRIAL | ~2.1M | Medium | Standardized parameter names |
| SPGLOBAL_TRIAL.XPRESSFEED.VAMETACD | SPGLOBAL_TRIAL | ~1.6M | Medium | Company-defined parameter names |
| SPGLOBAL_TRIAL.XPRESSFEED.VACDSDMAPPING | SPGLOBAL_TRIAL | ~1.3M | Medium | CD-to-SD parameter crosswalk |
| SPGLOBAL_TRIAL.XPRESSFEED.CIQCOMPANY | SPGLOBAL_TRIAL | ~37.5M | Large | CIQ company master (never scan) |
| SPGLOBAL_TRIAL.XPRESSFEED.CIQSYMBOL | SPGLOBAL_TRIAL | ~454K | Small | Symbol cross-reference (CIK lookup) |
| SPGLOBAL_TRIAL.XPRESSFEED.VASECTOR | SPGLOBAL_TRIAL | 11 | Small | Sector reference |
| SPGLOBAL_TRIAL.XPRESSFEED.VAINDUSTRY | SPGLOBAL_TRIAL | 191 | Small | Industry reference |
| SPGLOBAL_TRIAL.XPRESSFEED.VASCALE | SPGLOBAL_TRIAL | 10 | Small | Scale reference (Million, Billion) |
| SPGLOBAL_TRIAL.XPRESSFEED.VAUNIT | SPGLOBAL_TRIAL | 80 | Small | Unit reference (currency, %, days) |
| SPGLOBAL_TRIAL.XPRESSFEED.VASTATUS | SPGLOBAL_TRIAL | 9 | Small | Status reference (Active, Acquired) |
| DLT_LANDING.COMPS_PIPELINE.RAW_ARTEMIS_COMPS_CURATED_COMPS | DLT_LANDING | ~50K | Small | Pre-curated comps (338 companies) |
| DLT_LANDING.COMPS_PIPELINE.RAW_ARTEMIS_COMPS_ALIGNED_METRICS | DLT_LANDING | ~20K | Small | Aligned operating KPIs |
| COMMON.PROD_CORE.EZ_PROTOCOL_DATAHUB | COMMON | ~502K | Small | Protocol metrics (413 protocols) |
| COMMON.PROD_CORE.EZ_PROTOCOL_DATAHUB_BY_CHAIN | COMMON | ~531K | Small | Protocol metrics by chain |
| COMMON.PROD_CORE.EZ_STABLECOIN_METRICS | COMMON | ~260K | Small | Aggregated stablecoin metrics |
| COMMON.PROD_CORE.EZ_STABLECOIN_METRICS_BY_ADDRESS | COMMON | ~170B | Large | Address-level stablecoin flows |
| PC_DBT_DB.PROD.FACT_X402_ALL_TXNS | PC_DBT_DB | ~175M | Large | Agentic payment transactions |
| DLT_LANDING.PRIVATE_COMPANY_EXTRACTION.RAW_METRICS | DLT_LANDING | ~11.5K | Small | 24 private pre-IPO companies |

## Safety Tier Definitions

- **Small** (< 1M rows): No LIMIT required
- **Medium** (1M-500M rows): Default LIMIT 100K, max 500K. Filter by entity ID + period type.
- **Large** (500M+ rows): Default LIMIT 10K, max 100K. Filter by date range + entity filter.

## Join Key Map

```
EQUITY RESOLUTION:
  Ticker -> VACOMPANY (VATICKER) -> VACOMPANYID + COMPANYID
  COMPANYID -> CIQSYMBOL (SYMBOLTYPEID=21) -> CIK
  COMPANYID ≈ SPGLOBAL_COMPANY_ID (for GOLD tables)
  VACOMPANYID -> all VA tables (consensus, actuals, metadata)

CRYPTO RESOLUTION:
  Protocol name -> EZ_PROTOCOL_DATAHUB (ARTEMIS_ID)
  ARTEMIS_ID + DATE -> all COMMON tables

SEMANTIC JOINS (no formal FK):
  ARTEMIS_APPLICATION_ID = ARTEMIS_ID (stablecoin by address -> protocol datahub)
  VACDSDMAPPING bridges CD parameters <-> SD parameters
```

## Domain File Routing

```
Equities / financials / earnings        -> catalog/equity-fundamentals.md
Estimates / consensus / revisions       -> catalog/visible-alpha.md
Comparable companies / comps            -> catalog/comp-pipeline.md
Crypto / protocols / DeFi / stablecoins -> catalog/crypto-protocols.md
Agentic payments / x402                 -> catalog/agentic-payments.md
Private companies / pre-IPO             -> catalog/private-companies.md
Identity resolution / SQL examples      -> catalog/query-recipes.md
```
