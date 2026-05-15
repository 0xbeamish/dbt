# Drift correlation — empirical 1-to-1 with premint/bridge dim membership

**Purpose:** the empirical finding that legacy-vs-parity drift correlates 1-to-1 with `fact_<chain>_stablecoin_premint_addresses` / `bridge_addresses` membership across 6 ETH pegs.

**Status:** DONE this PR (Lens 3 — Joanna).

**Source doc:** `~/farm-artemis-data/lumbergh/planning/2026-05-14-cross-chain-premint-bridge-audit-joanna.md` §3.

---

## Headline

**Pegs with no premint/bridge surface (USDC, DAI, USDS-with-no-actual-flow) have zero structural drift. Pegs with active premint/bridge flow (USDe, crvUSD, USDT) have one-direction positive structural drift (parity > legacy) on 29/29 days.**

This is the load-bearing empirical finding of Lens 3: it confirms the USDe-trace hypothesis (Joanna 2026-05-13) generalizes — drift is not noise, not methodology drift, not a #4516 regression. It is determined by whether a (chain, peg) has rows in the legacy premint/bridge dim tables and whether those rows correspond to active on-chain flow.

## Empirical drift table — 6 ETH pegs, 29 complete days (2026-04-13 .. 2026-05-11)

| peg | premint addrs | bridge addrs | mean signed rel_diff | mean abs | max abs | sign-flip days |
|---|---:|---:|---:|---:|---:|---:|
| USDC_eth | 0 | 0 | **+0.00 %** | 0.00 % | 0.01 % | 12/29 (noise) |
| DAI_eth | 0 | 0 | **+0.00 %** | 0.00 % | 0.01 % | 16/29 (noise) |
| USDS_eth | 0 | 1 (no flow) | **−0.00 %** | 0.00 % | 0.00 % | 18/29 (noise) |
| USDT_eth | 1 | **8** | **+2.39 %** | 2.39 % | **+10.24 %** | **29/29** |
| crvUSD_eth | **15** | 0 | **+4.30 %** | 4.30 % | **+76.04 %** | **29/29** |
| USDe_eth | 1 (single-driver) | 0 | **+11.39 %** | 11.39 % | **+29.64 %** | **29/29** |

Window deliberately excludes 2026-05-12 (intra-day partial) — that day has a chain-wide −60% to −91% signature on every peg regardless of premint/bridge status (legacy fact materializes earlier in the day than the parity cube does for "today"; not drift, just rolling-window artifact).

## Magnitude scaling rationale

The magnitude of structural drift scales with the **fraction of the peg's daily volume flowing through premint/bridge contracts**:

- **USDe**: 100 % of USDe mints/redeems flow through the single MintingV2 contract → highest mean drift (+11.4 %). Single-driver pattern — every Ethena mint or redeem produces a row legacy zeros and nextgen counts.
- **crvUSD**: lending-market controllers mint/burn on demand → variable per day (max +76 % when one market dominates daily flow). Multi-driver pattern across 15 LLAMMA controllers; per-day drift = (controller mint+burn volume) / (total crvUSD volume).
- **USDT**: bridge flow is a smaller fraction of total USDT activity → smaller mean drift (+2.4 %), spikes on bridge-heavy days (+10 % outliers — see [`usdt_outlier_explanation.md`](usdt_outlier_explanation.md)).
- **USDS**: 1 bridge address registered but evidently zero flow through it in the 30-day window — drift remains 0. Pre-emptive band recommended for future bridge activation.
- **USDC + DAI**: 0 premint and 0 bridge addresses → both pipelines see identical mint/burn classification → 0 drift. The ~0.000% noise is float-precision.

## Snowflake source-of-truth queries

**Legacy daily transfer_volume** (peg = USDe contract used in the table above):

```sql
SELECT date::STRING AS block_date,
       SUM(stablecoin_transfer_volume) AS legacy_vol
FROM PC_DBT_DB.PROD.FACT_ETHEREUM_STABLECOIN_METRICS_ALL
WHERE date BETWEEN '2026-04-13' AND '2026-05-12'
  AND LOWER(contract_address) = '<peg_contract>'
GROUP BY 1
```

**Parity daily transfer_volume_usd (no m/b)** mirroring the comparison view:

```sql
SELECT block_date::STRING AS block_date,
       SUM(IFF(labeled_transfer_type NOT IN ('mint','burn'), transfer_volume_usd, 0)) AS parity_no_mb
FROM CORE.METRICS.PARITY_DAILY_EVM_TOKEN_TRANSFER_METRICS
WHERE block_date BETWEEN '2026-04-13' AND '2026-05-12'
  AND chain = 'ethereum'
  AND LOWER(contract_address) = '<peg_contract>'
  AND token_asset_class = 'stablecoin'
GROUP BY 1
```

Joined on `block_date`, rel_diff computed as `100 * (parity_no_mb - legacy_vol) / MAX(|legacy_vol|, |parity_no_mb|)`. Same shape applied per-peg; aggregated to the table above.

Reproduction script: `~/farm-artemis-data/joanna/projects/dbt/cross_chain_empirical.py` (Joanna 2026-05-14).

## File-of-record links

Legacy dim tables driving the correlation:

- ETH premint: [`../../../../models/staging/ethereum/fact_ethereum_stablecoin_premint_addresses.sql`](../../../../models/staging/ethereum/fact_ethereum_stablecoin_premint_addresses.sql)
- ETH bridge: [`../../../../models/staging/ethereum/fact_ethereum_stablecoin_bridge_addresses.sql`](../../../../models/staging/ethereum/fact_ethereum_stablecoin_bridge_addresses.sql)

Legacy macro that joins them and applies the mint/burn classification — [`../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql`](../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql) lines 379-405 for the ETH branch:

```sql
from_address = '0x0000000000000000000000000000000000000000'
    or event_name = 'Issue'
    or lower(from_address) in (select distinct (lower(premint_address))
                               from {{ ref("fact_ethereum_stablecoin_premint_addresses") }})
as is_mint,
to_address = '0x0000000000000000000000000000000000000000'
    or event_name = 'Redeem'
    or lower(to_address) in (select distinct (lower(premint_address))
                             from {{ ref("fact_ethereum_stablecoin_premint_addresses") }})
as is_burn,
lower(from_address) in (select distinct (lower(premint_address))
                        from {{ ref("fact_ethereum_stablecoin_bridge_addresses") }})
    as is_bridge_mint,
lower(to_address) in (select distinct (lower(premint_address))
                      from {{ ref("fact_ethereum_stablecoin_bridge_addresses") }})
    as is_bridge_burn,
```

The is_mint/is_burn/is_bridge_mint/is_bridge_burn flags then drive the `transfer_volume` column to zero in the aggregate ([line 423-425](../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql)):

```sql
case
    when not is_mint and not is_burn then amount
    else 0
end as transfer_volume,
```

— so legacy `stablecoin_transfer_volume` = 0 for any row where from/to is in the premint OR bridge dim. Nextgen `vw_evm_token_transfers_labeled` applies only `labeled_transfer_type='mint'` when `from=0x0` (canonical IERC20 only) — the legacy premint/bridge join is the source-of-divergence.

## Cross-references

- New finding (crvUSD/eth +76 % outlier): [`crvusd_finding.md`](crvusd_finding.md)
- USDT outlier explanation: [`usdt_outlier_explanation.md`](usdt_outlier_explanation.md)
- 17-chain inventory: [`chain_inventory.md`](chain_inventory.md)
- Ethereum dim-table refs: [`../dim_tables_by_chain/ethereum.md`](../dim_tables_by_chain/ethereum.md)
- Nextgen architecture coverage gap: [`../nextgen_architecture/data_coverage_gaps.md`](../nextgen_architecture/data_coverage_gaps.md)
