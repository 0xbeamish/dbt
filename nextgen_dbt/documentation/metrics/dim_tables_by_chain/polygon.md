# Dim tables — polygon

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for polygon.

**Status:** Lens 3 (Joanna) per-contract breakdown AND Lens 1 (Peter) macro coverage + asymmetry status — both filled. Hygiene correction (2026-05-25) via `/expand-stablecoin-universe polygon` — see § "Hygiene gap closure (2026-05-25)" below.

---

## Tables

| Table | rows | Source file (file-of-record link) |
|---|---:|---|
| `PC_DBT_DB.PROD.FACT_POLYGON_STABLECOIN_PREMINT_ADDRESSES` | 1 | [`../../../../models/staging/polygon/fact_polygon_stablecoin_premint_addresses.sql`](../../../../models/staging/polygon/fact_polygon_stablecoin_premint_addresses.sql) |

## Per-contract breakdown

| Contract | Symbol | Issuer | n addresses | Sample address | Type |
|---|---|---|---:|---|---|
| `0x00000000efe302beaa2b3e6e1b18d08d69a9012a` | AUSD | Agora | 1 | `0xa02318f858128c8d2048ef47171249e9b4a0deda` | premint |

## Notes

AUSD (Agora) on Polygon at the same address as Katana/Avalanche/Mantle/Monad. Polygon has only 1 premint address vs Katana's 3 — different mint endpoints used per chain.

## Snowflake source-of-truth query

```sql
SELECT LOWER(contract_address) AS contract_address,
       COUNT(*) AS n_addresses,
       ANY_VALUE(LOWER(premint_address)) AS sample_address
FROM PC_DBT_DB.PROD.FACT_POLYGON_STABLECOIN_PREMINT_ADDRESSES
GROUP BY 1
ORDER BY n_addresses DESC;
```

Last verified: 2026-05-14 by Lens 3 sweep (Joanna)..

## Macro coverage status (Lens 1) — ⚠ ASYMMETRY (dormant)

- Labels macro: **YES** — `stablecoin_metrics_automatic_labels.sql:31` premint-only elif (`polygon`).
- Transfers macro: **NO** — polygon falls into the default-EVM branch but premint reference is gated by `{% if chain in ("ethereum") %}` at lines 381-386. Polygon transfers NOT tagged via the premint dim.

**Current empirical state:** premint address holds $0.00026 (dust) supply with 0 transfers in 30d. Code-level asymmetry exists but doesn't materialize in current data. Sister bug to avalanche (#4568) — share fix. See [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md) §3.

## Hygiene gap closure (2026-05-25)

Run of `/expand-stablecoin-universe polygon` — 5th chain in the proactive sweep series (ethereum, arbitrum, base, optimism prior).

**Phase 2 (legacy authority translation):** 0 new rows. Legacy `_PREMINT_ADDRESSES` carries one row (`0xa02318f858128c8d2048ef47171249e9b4a0deda` → AUSD), already present in nextgen seed as both a `treasury` dim row and a `token_issuer_held` crosswalk row. No `_BRIDGE_ADDRESSES` table for polygon — `_bridge_addresses` coverage today is arbitrum/ethereum/tron only.

**Phase 1.5 (existing-row hygiene audit):** 1 HIGH-confidence correction.

| `contract_address` | column | before | after | inference |
|---|---|---|---|---|
| `0xa02318f858128c8d2048ef47171249e9b4a0deda` | `protocol_code` | `unknown` | `agora` | Rule H1.1 — same-address-cross-chain match against katana `agora`; Rule H1.2 — linked-token (AUSD) protocol inheritance also yields `agora`. Both ladder steps agree at HIGH confidence. |

**Phase 1.6 (emitted-data coverage cross-check):** 0 gaps in 30-day window against `FACT_POLYGON_STABLECOIN_BALANCES` + `FACT_POLYGON_STABLECOIN_METRICS_ALL` + `AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS`. No `MISSING_FROM_LEGACY_META + MISSING_FROM_NEXTGEN_SEED` blocking findings; no DAG anomalies (`MISSING_FROM_LEGACY_META + in_nextgen_seed`); no legacy contracts missing from nextgen.

**Phase 3 (inline-literal semantic scan):** 0 actionable findings. Scanned compiled `ez_polygon_stablecoin_metrics_by_address_with_labels`, `fact_polygon_stablecoin_balances`, `fact_polygon_stablecoin_transfers`, `fact_polygon_stablecoin_fees`, `fact_polygon_p2p_stablecoin_transfers`. Only literal extracted was the address-zero sentinel `0x0000...0000` (mint/burn marker — not a custody address).

**Phase 2.E (chain-list-membership audit):** informational findings, no auto-edit:

| File:line | Branch | Polygon in branch? | Note |
|---|---|---|---|
| `macros/stablecoins/stablecoin_metrics_automatic_labels.sql:31` | `chain in ('solana','celo','ton','sui','polygon','avalanche','aptos','kaia','katana','near')` (premint-only) | YES | covered |
| `macros/stablecoins/stablecoin_metrics_automatic_labels.sql:12` | `chain in ('ethereum','tron')` (premint + bridge w/ FDUSD exemption) | NO | polygon takes the elif at line 31 — premint-only path is intentional given polygon has no `_bridge_addresses` |
| `macros/stablecoins/stablecoin_balances.sql:25/28` | `'solana'` / 18-chain custom-source list | NO | polygon takes the default-EVM branch via `flipside_polygon_evm_v3` — correct |
| `macros/stablecoins/agg_chain_stablecoin_transfers.sql:381/390/397/417` | `chain in ('ethereum')` premint-ref blocks | NO | documented asymmetry — polygon's premint dim NOT joined to transfers macro; AUSD premint holds dust ($0.00026), 0 transfers in 30d — current dormant per the asymmetry note above |
| `macros/p2p/p2p_stablecoin_transfers.sql:9` | `'solana','near','ton','ripple','hyperevm','provenance'` | NO | polygon takes default-EVM branch — correct |
| `models/metrics/stablecoins/breakdowns/fact_stablecoin_mint_redemption_activity_symbol.sql:9` | `chain_list = ['ethereum','base','tron','solana','polygon','bsc','mantle','katana','avalanche']` | YES | covered |

Pre-merge baseline counts (against `RAW.PROTOCOLS_METADATA.protocol_contracts_token_relationships_seed`):

```sql
SELECT relationship_type, COUNT(*) AS n
FROM RAW.PROTOCOLS_METADATA.protocol_contracts_token_relationships_seed
WHERE chain = 'polygon'
GROUP BY relationship_type ORDER BY n DESC;
-- token_issuer_held: 1 (unchanged post-merge — no crosswalk rows added in this PR)
```

`protocol_contracts_seed` row count unchanged (in-place hygiene edit on one column). `dbt seed --target dev` returned `CREATE 486` for protocol_contracts_seed (matches pre-edit count) and `CREATE 82` for the crosswalk seed.

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
