# USDT/eth — outlier days explained

**Purpose:** explain the 3 USDT/eth outlier days (April 23, April 30, May 8) at +8–10 % drift. Empirically explains #4563 as same root cause as #4561 — bridge flow on those days exceeded baseline, and legacy zeros bridge-classified rows.

**Status:** DONE this PR (Lens 3 — Joanna). Closes #4563.

**Source doc:** `~/farm-artemis-data/lumbergh/planning/2026-05-14-cross-chain-premint-bridge-audit-joanna.md` §4 "USDT on ETH" + headline #3.

---

## Headline

**8 USDT bridge addresses + flow concentration on 3 specific days = +8–10 % drift spikes.** Bridge flow is normally a smaller fraction of total USDT activity (steady-state mean drift +2.4 %), but spikes on bridge-heavy days. Same root cause as USDe drift; smaller magnitude in steady state because USDT has more total volume.

`FACT_ETHEREUM_STABLECOIN_BRIDGE_ADDRESSES` contains 8 rows for USDT (`0xdac17f958d2ee523a2206206994597c13d831ec7`). Each represents an institutional CEX bridge contract — flow through these addresses is treated as `is_bridge_mint` / `is_bridge_burn` by legacy and zeroed in `transfer_volume`; nextgen labels them as regular `bridge_transfer` / `contract_to_contract` and counts them.

## Daily breakdown — top 6 drift days (29 complete days)

| date | legacy ($B) | parity_no_mb ($B) | diff ($B) | rel_diff |
|---|---:|---:|---:|---:|
| **2026-05-08** | 22.31 | 24.85 | +2.54 | **+10.24 %** ⚠ |
| **2026-04-23** | 21.77 | 24.18 | +2.41 | **+9.97 %** ⚠ |
| **2026-04-30** | 17.30 | 18.83 | +1.53 | **+8.11 %** ⚠ |
| 2026-04-18 | 20.97 | 22.23 | +1.26 | +5.67 % |
| 2026-04-21 | 31.44 | 33.03 | +1.59 | +4.81 % |
| 2026-04-20 | 30.55 | 31.61 | +1.06 | +3.35 % |

**The 3 outlier days (April 23, April 30, May 8) match exactly the dates flagged in #4563.** Same root cause as #4561 — bridge flow on those days exceeded the typical baseline, and legacy zeros out those bridge-classified rows.

## Why these 3 days specifically

Each bridge address represents an institutional bridge (CEX or large counter-party). On most days, total bridge flow is ~2 % of USDT daily volume; on days when one or two of those bridges have abnormally-high flow (large institutional in/out), the bridge share of daily volume spikes to 8–10 %.

Likely candidates for the spike days:
- **2026-05-08**: bridge flow $2.54B day-of — possibly aligned with Binance or other major CEX bridge rebalancing.
- **2026-04-23**: bridge flow $2.41B — pattern looks similar.
- **2026-04-30**: bridge flow $1.53B — month-end institutional rebalancing.

These are hypotheses worth confirming via per-bridge-address transaction trace; not load-bearing for the lens conclusion. The mechanism — bridge dim join → legacy zeros → nextgen counts → drift — is empirically established regardless of which specific bridge had the spike on each day.

## Snowflake query

```sql
SELECT date::STRING AS block_date, SUM(stablecoin_transfer_volume) AS legacy_vol
FROM PC_DBT_DB.PROD.FACT_ETHEREUM_STABLECOIN_METRICS_ALL
WHERE date BETWEEN '2026-04-13' AND '2026-05-12'
  AND LOWER(contract_address) = '0xdac17f958d2ee523a2206206994597c13d831ec7'  -- USDT
GROUP BY 1;
```

Parity-side mirror swaps source — see [`drift_correlation.md`](drift_correlation.md).

## Closes #4563

dbt#4563 ("investigate: USDT 3-outlier-day drift") flagged these days as a follow-up needing root-cause identification. This audit's empirical correlation between premint/bridge surface and observed drift, combined with the USDT contract's 8 bridge addresses in `FACT_ETHEREUM_STABLECOIN_BRIDGE_ADDRESSES`, explains the outlier mechanism. Recommend closing #4563 as duplicate of #4561 once the parent audit decides the implementation path (Path A bands per [`drift_correlation.md`](drift_correlation.md) recommendations is the v1 fix).

## File-of-record links

- Legacy bridge dim: [`../../../../models/staging/ethereum/fact_ethereum_stablecoin_bridge_addresses.sql`](../../../../models/staging/ethereum/fact_ethereum_stablecoin_bridge_addresses.sql) — USDT contract `0xdac17f958d2ee523a2206206994597c13d831ec7` row count: 8 bridge addresses.
- Legacy macro that joins it: [`../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql`](../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql) lines 397-405 (ETH branch — `is_bridge_mint` / `is_bridge_burn` flags).

## Cross-references

- Drift correlation overview: [`drift_correlation.md`](drift_correlation.md)
- crvUSD sibling finding (premint variant): [`crvusd_finding.md`](crvusd_finding.md)
- Ethereum dim-table refs: [`../dim_tables_by_chain/ethereum.md`](../dim_tables_by_chain/ethereum.md)
- Closes: dbt#4563
