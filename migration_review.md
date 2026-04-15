# RESULTS DB Migration Review

## Overview

Migration of ez_metrics models from per-protocol databases (`database="<name>"`, `schema="core"`) to a centralized RESULTS database (`database='RESULTS'`, `schema='EZ_METRICS'` / `schema='EZ_METRICS_BY_DIMENSION'`).

## Exclusions

| Category | DBs | Reason |
|----------|-----|--------|
| No model files | BRAINTRUST, CEP, DFK, FGNX, FIGR_HELOC, FILECOIN, KINETIQ_MARKETS, MULTICHAIN, PARALLEL_FINANCE, SKY | No ez_metrics models found |
| Already migrated | CURVANCE, FIDD, GEARBOX, NEVERLAND, USAT | Already using RESULTS |
| Non-standard setup | CHAIN_DAT | Only has `_by_token`, uses `group="dat_ez_metrics"` |
| Non-standard setup | DEFILLAMA | Uses `_by_chains`/`_by_protocols` (non-standard dimension names), no main ez_metrics |
| Stablecoin models | KATANA, MONAD | `stablecoin_metrics_by_address_with_labels` excluded (standard ez_metrics still migrated) |

## Migration Stats

- **Total DBs migrated:** 171
- **Total files modified:** 229
- **Batches:** 4

### Batch 1 (43 DBs, 56 files): BISWAP → EXTENDED
### Batch 2 (42 DBs, 59 files): FALCON_FINANCE → M0
### Batch 3 (43 DBs, 51 files): MATIC → SOCIETE_GENERALE (includes OUSG)
### Batch 4 (43 DBs, 63 files): SOFI → ZEROFI (includes SQUADS from snowflake_closed_source)
