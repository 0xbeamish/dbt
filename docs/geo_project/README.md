# Geo Project: Stablecoin Geographic Intelligence

**Status**: PR #3011 ready for review
**Last Updated**: 2026-02-08
**Branch**: `geo-analysis`

---

## Overview

This project adds geographic intelligence capabilities to Artemis stablecoin analytics, enabling analysis of:
- Cross-border vs domestic stablecoin flows
- Regional USDT vs USDC preferences
- Top payment corridors by country pair
- Chain adoption by geographic region

---

## What We Built

### New Models

| Model | Description | Location |
|-------|-------------|----------|
| `agg_daily_stablecoin_corridors_by_geo.sql` | Cross-border corridor analysis by sender/receiver country | `models/metrics/stablecoins/breakdowns/custom_charts/` |

### Modified Models

| Model | Change | Location |
|-------|--------|----------|
| `agg_daily_custom_charts_breakdown_by_geo.sql` | Added tron, base, celo chains (was only ethereum, solana) | `models/metrics/stablecoins/breakdowns/custom_charts/` |

### Documentation

| File | Description |
|------|-------------|
| `README.md` | This file - project overview for collaborators |
| `GEO_ANALYSIS_FINDINGS.md` | Key findings, data tables, narratives |
| `GEO_ANALYSIS_FRAMEWORK.md` | Methodology, metrics definitions, architecture |
| `RESEARCH_LOG.md` | Query history, schema discoveries, learnings |

---

## Key Design Decisions

### 1. Exclusion Strategy (114M addresses filtered)

We exclude non-P2P addresses to focus on retail/person-to-person flows:

```sql
-- Excluded categories
artemis_category_id IN ('cefi', 'bridge', 'infrastructure', 'defi', 'stablecoin')

-- Excluded subcategories
artemis_sub_category_id IN ('cex', 'bridge', 'market_maker', 'amm', 'dex', 'aggregator', 'spot')
```

**Rationale**: Exchange deposits, DeFi swaps, and bridge transfers don't represent true geographic payment flows.

### 2. Geo Label Source

Uses `dim_geo_labels` table which maps addresses to countries via:
- IP geolocation from on-chain activity patterns
- Exchange KYC data (anonymized)
- Self-reported data from protocols

**Coverage**: ~700M labeled addresses per chain
**Confidence**: Medium - depends on label accuracy

### 3. Transfer Type Classification

```sql
CASE
  WHEN sender_country IS NULL OR receiver_country IS NULL THEN 'unlabeled'
  WHEN sender_country = receiver_country THEN 'domestic'
  ELSE 'cross_border'
END
```

---

## Key Findings

### Cross-Border vs Domestic (Labeled Flows)
| Type | Volume | % |
|------|--------|---|
| Domestic | $3.35T | 91.2% |
| Cross-Border | $325B | 8.8% |

### Top Corridors
1. US ↔ Brazil: $71B (22% of cross-border)
2. US ↔ UK: $21B
3. US ↔ Hong Kong: $17B

### Regional USDT vs USDC Preferences
| Country | USDT | USDC |
|---------|------|------|
| Turkey | 99.7% | 0.3% |
| UK | 6.8% | 93.2% |
| US | 26.6% | 73.4% |
| Brazil | 49.2% | 50.8% |

---

## How to Use

### Build Models (Dev)
```bash
cd dbt && source syncenv <<< "n"

# Build corridor model
dbt build -s agg_daily_stablecoin_corridors_by_geo --full-refresh

# Build geo breakdown model
dbt build -s agg_daily_custom_charts_breakdown_by_geo --full-refresh
```

### Query Data
```sql
-- Top cross-border corridors
SELECT corridor, symbol, SUM(volume_usd)/1e9 as volume_b
FROM DEV.DEV_LUCAS.AGG_DAILY_STABLECOIN_CORRIDORS_BY_GEO
WHERE transfer_type = 'cross_border' AND symbol IN ('USDT', 'USDC')
GROUP BY 1, 2 ORDER BY 3 DESC LIMIT 20;

-- USDT vs USDC by country
SELECT sender_country, symbol, SUM(volume_usd)/1e9 as volume_b
FROM DEV.DEV_LUCAS.AGG_DAILY_STABLECOIN_CORRIDORS_BY_GEO
WHERE symbol IN ('USDT', 'USDC') AND sender_country IS NOT NULL
GROUP BY 1, 2 ORDER BY 3 DESC;
```

---

## Outstanding Work

### Immediate (Before Merge)
- [ ] PR #3011 review and approval
- [ ] Address any reviewer feedback

### Post-Merge
- [ ] Run full refresh on prod for both models
- [ ] Validate prod data matches dev results
- [ ] Monitor initial query performance

### Future Enhancements
- [ ] Add monthly aggregation model for long-term trends
- [ ] Add receiver_subregion to corridor model output
- [ ] Expand to additional chains (polygon, arbitrum, optimism)
- [ ] Add time-series analysis (corridor growth over time)
- [ ] Integrate with dashboard visualizations

---

## PR Information

**PR**: https://github.com/Artemis-xyz/dbt/pull/3011
**Branch**: `geo-analysis`
**Base**: `main`

### Commits
1. `feat(stablecoins): add corridor geo model for cross-border analysis`
2. `feat(stablecoins): extend geo breakdown model to include tron, base, celo`
3. `feat(stablecoins): add DeFi exclusions to corridor geo model`
4. `docs: add geo analysis project documentation`

### Post-Merge Commands
```bash
cd dbt && source syncenv <<< "n"
dbt build -s agg_daily_custom_charts_breakdown_by_geo --full-refresh --target prod
dbt build -s agg_daily_stablecoin_corridors_by_geo --full-refresh --target prod
```

---

## Contact

For questions about this project, check the documentation files in this folder or review the PR discussion.
