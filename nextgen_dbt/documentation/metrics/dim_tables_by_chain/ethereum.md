# Dim tables — ethereum

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for ethereum. Densest surface in the cross-chain inventory: 17 premint rows + 9 bridge rows across 5 distinct stablecoin contracts.

**Status:** Lens 3 (Joanna) per-contract breakdown + Snowflake query + symbol resolution AND Lens 1 (Peter) file:line citations + verbatim VALUES snippets + macro coverage status — both filled.

---

## Tables

| Table | rows | Source file (file-of-record link) |
|---|---:|---|
| `PC_DBT_DB.PROD.FACT_ETHEREUM_STABLECOIN_PREMINT_ADDRESSES` | 17 | [`../../../../models/staging/ethereum/fact_ethereum_stablecoin_premint_addresses.sql`](../../../../models/staging/ethereum/fact_ethereum_stablecoin_premint_addresses.sql) |
| `PC_DBT_DB.PROD.FACT_ETHEREUM_STABLECOIN_BRIDGE_ADDRESSES` | 9 | [`../../../../models/staging/ethereum/fact_ethereum_stablecoin_bridge_addresses.sql`](../../../../models/staging/ethereum/fact_ethereum_stablecoin_bridge_addresses.sql) |

## Per-contract breakdown — premint addresses (3 contracts, 17 addresses)

| Contract | Symbol | Issuer | n premint addresses | Drift contribution (30-day mean) | Notes |
|---|---|---|---:|---:|---|
| `0xf939e0a03fb07f59a73314e73794be0e57ac1b4e` | **crvUSD** | Curve | **15** | **+4.30 %** | LLAMMA controllers — each Curve lending market has its own crvUSD-minting controller. See [`../cross_chain_anchor/crvusd_finding.md`](../cross_chain_anchor/crvusd_finding.md). |
| `0x4c9edd5852cd905f086c759e8383e09bff1e68b3` | **USDe** | Ethena | 1 (`0x5d3a1Ff…ef34`) | **+11.39 %** | Single-driver MintingV2 contract — anchor case. 100 % of USDe mint/redeem flows through this. See [USDe row-level trace](../../../../../../../farm-artemis-data/lumbergh/planning/2026-05-13-usde-rowlevel-trace-joanna.md). |
| `0xdac17f958d2ee523a2206206994597c13d831ec7` | **USDT** | Tether | 1 | (small share of drift; bridge dim is the bigger USDT driver) | Tether treasury/issuer address. |

## Per-contract breakdown — bridge addresses (2 contracts, 9 addresses)

| Contract | Symbol | Issuer | n bridge addresses | Drift contribution (30-day mean) | Notes |
|---|---|---|---:|---:|---|
| `0xdac17f958d2ee523a2206206994597c13d831ec7` | **USDT** | Tether | **8** | **+2.39 %** (mean), +10.24 % max on bridge-heavy days | Institutional CEX bridges. Drives the 3 outlier days (April 23 / April 30 / May 8). See [`../cross_chain_anchor/usdt_outlier_explanation.md`](../cross_chain_anchor/usdt_outlier_explanation.md). |
| `0xdc035d45d973e3ec169d2276ddab16f1e407384f` | **USDS** | MakerDAO (post-rebrand) | 1 | 0 % (no observed flow in 30-day window) | New MakerDAO stablecoin. Bridge address registered but apparently zero flow currently. Pre-emptive ±-band recommended for future activation. |

## NOT in either dim table on ETH

- `0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48` — **USDC** (Circle). Mints via canonical `from=0x0` events only.
- `0x6b175474e89094c44da98b954eedeac495271d0f` — **DAI** (MakerDAO classic). Mints via MakerDAO CDPs which emit canonical `from=0x0`.

Both have drift = 0.000 % across the 30-day window per [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md). Confirms the "no premint/bridge → no drift" hypothesis.

## Snowflake source-of-truth queries

**Enumerate the premint rows:**

```sql
SELECT LOWER(contract_address) AS contract_address,
       COUNT(*) AS n_addresses,
       ANY_VALUE(LOWER(premint_address)) AS sample_address
FROM PC_DBT_DB.PROD.FACT_ETHEREUM_STABLECOIN_PREMINT_ADDRESSES
GROUP BY 1
ORDER BY n_addresses DESC;
```

**Enumerate the bridge rows:**

```sql
SELECT LOWER(contract_address) AS contract_address,
       COUNT(*) AS n_addresses,
       ANY_VALUE(LOWER(premint_address)) AS sample_address
FROM PC_DBT_DB.PROD.FACT_ETHEREUM_STABLECOIN_BRIDGE_ADDRESSES
GROUP BY 1
ORDER BY n_addresses DESC;
```

Last verified: 2026-05-14 by Lens 3 sweep (Joanna). Reproduction script: `~/farm-artemis-data/joanna/projects/dbt/cross_chain_premint_sweep.py`.

## Legacy classification rule that joins these dims

[`../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql`](../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql) lines 379-405 (ETH branch):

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

Then at line 423-425:

```sql
case
    when not is_mint and not is_burn then amount
    else 0
end as transfer_volume,
```

Any row matching the premint or bridge dim → `transfer_volume = 0` in legacy. Nextgen labels the same rows as `contract_to_contract` / `contract_to_wallet` / `wallet_to_contract` / `bridge_transfer` and counts them in `parity_no_mb` — source of the structural drift.

## Verbatim from dim-table SQL files (Lens 1)

### Head of [`fact_ethereum_stablecoin_premint_addresses.sql:1-50`](../../../../models/staging/ethereum/fact_ethereum_stablecoin_premint_addresses.sql)

```sql
{{ config(materialized="table") }}
-- Premint addresses for ethereum are representative of USDT that has been bridged to other L2s
select contract_address, premint_address
from
    (
        values
            -- Un-released Supply
            (
                '0xdAC17F958D2ee523a2206206994597C13D831ec7',
                '0x5754284f345afc66a98fbb0a0afe71e0f007b949'
            ),
            -- crvUSD pegKeeper
            (
                '0xf939e0a03fb07f59a73314e73794be0e57ac1b4e',
                '0x9201da0D97CaAAff53f01B2fB56767C7072dE340'
            ),
            ...
```

File comment header is misleading — also includes crvUSD pegKeeper (5), crvUSD controller (9), crvUSD Yield Basis Factory (1), Ethena OFT (1) — 17 rows total.

### Head of [`fact_ethereum_stablecoin_bridge_addresses.sql:1-30`](../../../../models/staging/ethereum/fact_ethereum_stablecoin_bridge_addresses.sql)

```sql
{{ config(materialized="table") }}
-- Premint addresses for ethereum are representative of USDT that has been bridged to other L2s
select contract_address, premint_address
from
    (
        values
            -- USDT
            --  Polygon
            --      Matic Bridge
            (
                '0xdAC17F958D2ee523a2206206994597C13D831ec7',
                '0x40ec5B33f54e0E8A33A975908C5BA1c14e5BbbDf'
            ),
            ...
```

The BSC bridge `0x47ac0Fb4F2D84898e4D9E7b4DaB3C24507a6D503` is the address in the [`stablecoin_metrics_automatic_labels.sql:25-27`](../../../../macros/stablecoins/stablecoin_metrics_automatic_labels.sql) hardcoded exemption — paired with `0xc5f0f7b66764F6ec8C8Dff7BA683102295E16409` (USD1, where this address holds circulating supply rather than bridge supply). See [`../legacy_methodology/supply_zeroing.md`](../legacy_methodology/supply_zeroing.md) §3.

## Macro coverage status (Lens 1)

ETH is the canonical full-coverage chain for both macros:

- **Labels macro** at [`stablecoin_metrics_automatic_labels.sql:12-30`](../../../../macros/stablecoins/stablecoin_metrics_automatic_labels.sql): ETH/tron branch UNIONs both bridge + premint dim into the IN-list.
- **Transfers macro** at [`agg_chain_stablecoin_transfers.sql:379-405`](../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql): default-EVM branch with `{% if chain in ("ethereum") %}` conditional referencing both dim tables for is_mint / is_burn / is_bridge_mint / is_bridge_burn.

Symmetric coverage; no asymmetry. Use as the canonical template for parity-cube fold-in.

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- USDe trace (anchor case): `~/farm-artemis-data/lumbergh/planning/2026-05-13-usde-rowlevel-trace-joanna.md`
- crvUSD finding: [`../cross_chain_anchor/crvusd_finding.md`](../cross_chain_anchor/crvusd_finding.md)
- USDT outlier explanation: [`../cross_chain_anchor/usdt_outlier_explanation.md`](../cross_chain_anchor/usdt_outlier_explanation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
- Nextgen architecture coverage gap: [`../nextgen_architecture/data_coverage_gaps.md`](../nextgen_architecture/data_coverage_gaps.md)
