# Cross-chain inventory — 17 chains with premint/bridge dim tables

**Purpose:** authoritative inventory of which chains have legacy premint/bridge dim tables. 19 (chain, table) entries across 17 chains.

**Status:** DONE this PR (Lens 3 — Joanna).

**Source doc:** `~/farm-artemis-data/lumbergh/planning/2026-05-14-cross-chain-premint-bridge-audit-joanna.md` §1.

---

## Inventory — sourced from `PC_DBT_DB.PROD.INFORMATION_SCHEMA.TABLES`

Snowflake query:

```sql
SELECT TABLE_NAME, ROW_COUNT, LAST_ALTERED::STRING AS LAST_ALTERED
FROM PC_DBT_DB.INFORMATION_SCHEMA.TABLES
WHERE TABLE_SCHEMA = 'PROD'
  AND (TABLE_NAME ILIKE 'FACT\_%\_STABLECOIN\_PREMINT\_ADDRESSES' ESCAPE '\\'
       OR TABLE_NAME ILIKE 'FACT\_%\_STABLECOIN\_BRIDGE\_ADDRESSES' ESCAPE '\\')
ORDER BY TABLE_NAME;
```

Result (2026-05-14):

| Chain | Premint addresses table | rows | Bridge addresses table | rows | Per-chain dim doc |
|---|---|---:|---|---:|---|
| **ethereum** | `FACT_ETHEREUM_STABLECOIN_PREMINT_ADDRESSES` | **17** | `FACT_ETHEREUM_STABLECOIN_BRIDGE_ADDRESSES` | **9** | [`../dim_tables_by_chain/ethereum.md`](../dim_tables_by_chain/ethereum.md) |
| solana | `FACT_SOLANA_STABLECOIN_PREMINT_ADDRESSES` | **18** | — | — | [`../dim_tables_by_chain/solana.md`](../dim_tables_by_chain/solana.md) |
| katana | `FACT_KATANA_STABLECOIN_PREMINT_ADDRESSES` | 3 | — | — | [`../dim_tables_by_chain/katana.md`](../dim_tables_by_chain/katana.md) |
| sui | `FACT_SUI_STABLECOIN_PREMINT_ADDRESSES` | 2 | — | — | [`../dim_tables_by_chain/sui.md`](../dim_tables_by_chain/sui.md) |
| aptos | `FACT_APTOS_STABLECOIN_PREMINT_ADDRESSES` | 1 | — | — | [`../dim_tables_by_chain/aptos.md`](../dim_tables_by_chain/aptos.md) |
| avalanche | `FACT_AVALANCHE_STABLECOIN_PREMINT_ADDRESSES` | 1 | — | — | [`../dim_tables_by_chain/avalanche.md`](../dim_tables_by_chain/avalanche.md) |
| celo | `FACT_CELO_STABLECOIN_PREMINT_ADDRESSES` | 1 | — | — | [`../dim_tables_by_chain/celo.md`](../dim_tables_by_chain/celo.md) |
| kaia | `FACT_KAIA_STABLECOIN_PREMINT_ADDRESSES` | 1 | — | — | [`../dim_tables_by_chain/kaia.md`](../dim_tables_by_chain/kaia.md) |
| near | `FACT_NEAR_STABLECOIN_PREMINT_ADDRESSES` | 1 | — | — | [`../dim_tables_by_chain/near.md`](../dim_tables_by_chain/near.md) |
| polygon | `FACT_POLYGON_STABLECOIN_PREMINT_ADDRESSES` | 1 | — | — | [`../dim_tables_by_chain/polygon.md`](../dim_tables_by_chain/polygon.md) |
| sei | `FACT_SEI_STABLECOIN_PREMINT_ADDRESSES` | 1 | — | — | [`../dim_tables_by_chain/sei.md`](../dim_tables_by_chain/sei.md) |
| ton | `FACT_TON_STABLECOIN_PREMINT_ADDRESSES` | 1 | — | — | [`../dim_tables_by_chain/ton.md`](../dim_tables_by_chain/ton.md) |
| tron | `FACT_TRON_STABLECOIN_PREMINT_ADDRESSES` | 1 | `FACT_TRON_STABLECOIN_BRIDGE_ADDRESSES` | 1 | [`../dim_tables_by_chain/tron.md`](../dim_tables_by_chain/tron.md) |
| arbitrum | — | — | `FACT_ARBITRUM_STABLECOIN_BRIDGE_ADDRESSES` | 1 | [`../dim_tables_by_chain/arbitrum.md`](../dim_tables_by_chain/arbitrum.md) |
| provenance | (empty) | 0 | (empty) | 0 | [`../dim_tables_by_chain/provenance.md`](../dim_tables_by_chain/provenance.md) |
| tempo | (empty) | 0 | — | — | [`../dim_tables_by_chain/tempo.md`](../dim_tables_by_chain/tempo.md) |

**Totals: 19 (chain, table) entries across 17 chains. 17 active (non-empty) tables; 2 chains with empty tables (provenance, tempo) — schema present but no addresses registered yet.**

## Top concentrations

- **ETH (17 premint + 9 bridge = 26 rows)** — densest surface. 3 contracts in premint (USDT 1, USDe 1, **crvUSD 15**); 2 contracts in bridge (USDT 8, USDS 1). See [`../dim_tables_by_chain/ethereum.md`](../dim_tables_by_chain/ethereum.md).
- **Solana (18 premint rows across 4 contracts)** — biggest non-ETH surface. Will exhibit similar drift to USDe/crvUSD when the SVM parity cube lands. See [`../dim_tables_by_chain/solana.md`](../dim_tables_by_chain/solana.md).
- **Katana (3 premint rows, 1 contract — AUSD)** + **Sui (2 premint, 1 contract)** are next.
- **All other chains: 1 premint each + occasionally 1 bridge.** Single-contract surfaces (typically the chain's USDT or USDC deployment with Tether-treasury-style premint).

## Chains NOT in the inventory (canonical-mint-only)

Per `agg_chain_stablecoin_transfers.sql` chain-dispatch, the following chains use **canonical `from=0x0` / `to=0x0` only** with no premint/bridge dim join: `mantle`, `sonic`, `hyperevm`, `linea`, `plasma`, `monad`, `tempo`. These chains will exhibit `~0 % drift` for any stablecoin deployed on them — the same shape as USDC/DAI on ETH.

Per the empirical correlation in [`drift_correlation.md`](drift_correlation.md): chains/pegs without premint/bridge dim entries have drift indistinguishable from float-precision noise. The 17 chains listed above are the **complete population** of chains where the legacy → parity methodology mismatch can structurally show up.

## Non-EVM architectural correspondence

Non-EVM chains (Solana, Tron, TON, Aptos, Sui, Near, Stellar, Ripple) use chain-specific classification logic in `agg_chain_stablecoin_transfers.sql` but **the underlying pattern is identical**: premint/bridge addresses are joined inline and treated as mint/burn-equivalent. Per-chain rule summary:

| Chain | Mint rule | Equivalent to ETH's premint logic? |
|---|---|---|
| ethereum | `from = 0x0 OR event_name = 'Issue' OR from ∈ premint` (+ `bridge`) | canonical |
| solana | UNION-3-cases (mint/burn instructions + premint transfers) | similar — premint instead of `from=0x0` |
| tron | `from = 'T9yD…' OR from ∈ premint` (+ `bridge`) | similar — chain-specific "zero" + premint + bridge |
| ton | `type = 'mint' OR from ∈ premint` | similar — event-type + premint |
| celo / kaia / aptos / sei / katana / near | `from ∈ ('0x0','system') OR from ∈ premint` | canonical zero + premint |
| sui / avalanche / polygon | `from = '0x0' OR from ∈ premint` | canonical zero + premint |
| mantle / sonic / hyperevm / arbitrum / linea / plasma / monad / tempo | `from = '0x0'` only (no premint join) | **canonical-only** — no premint surface |

Arbitrum is the special case: it uses canonical mint rule only (no premint), but DOES have a bridge dim (1 address — USDC bridge). The bridge rule is `to ∈ bridge → is_bridge_burn` / `from ∈ bridge → is_bridge_mint`.

## File-of-record links

- Legacy chain-dispatch macro: [`../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql`](../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql)
- Per-chain dim references: [`../dim_tables_by_chain/`](../dim_tables_by_chain/) (one file per chain in the inventory above)

## Cross-references

- Empirical drift correlation: [`drift_correlation.md`](drift_correlation.md)
- crvUSD new finding (largest non-USDe drift on ETH): [`crvusd_finding.md`](crvusd_finding.md)
- USDT outlier explanation (closes #4563): [`usdt_outlier_explanation.md`](usdt_outlier_explanation.md)
- Nextgen architecture coverage gap: [`../nextgen_architecture/data_coverage_gaps.md`](../nextgen_architecture/data_coverage_gaps.md)
