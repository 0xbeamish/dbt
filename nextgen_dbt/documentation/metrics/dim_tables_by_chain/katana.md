# Dim tables — katana

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for katana.

**Status:** Lens 3 (Joanna) per-contract breakdown AND Lens 1 (Peter) macro coverage — both filled. `protocol_code` hygiene correction (2026-05-26) via `/expand-stablecoin-universe katana` — see § protocol_code hygiene closure below.

---

## Tables

| Table | rows | Source file (file-of-record link) |
|---|---:|---|
| `PC_DBT_DB.PROD.FACT_KATANA_STABLECOIN_PREMINT_ADDRESSES` | 3 | [`../../../../models/staging/katana/fact_katana_stablecoin_premint_addresses.sql`](../../../../models/staging/katana/fact_katana_stablecoin_premint_addresses.sql) |

## Per-contract breakdown

| Contract | Symbol | Issuer | n addresses | Sample address | Type |
|---|---|---|---:|---|---|
| `0x00000000efe302beaa2b3e6e1b18d08d69a9012a` | AUSD | Agora | 3 | `0xa02318f858128c8d2048ef47171249e9b4a0deda` | premint |

## Notes

AUSD (Agora) is a multi-chain stablecoin deployed at the same address `0x00000000efe302beaa2b3e6e1b18d08d69a9012a` on Katana, Polygon, Avalanche, Mantle, Monad. Katana has 3 premint addresses (more than Polygon's 1 for the same contract) — implies Katana has a more contract-mediated mint flow than Polygon.

## Snowflake source-of-truth query

```sql
SELECT LOWER(contract_address) AS contract_address,
       COUNT(*) AS n_addresses,
       ANY_VALUE(LOWER(premint_address)) AS sample_address
FROM PC_DBT_DB.PROD.FACT_KATANA_STABLECOIN_PREMINT_ADDRESSES
GROUP BY 1
ORDER BY n_addresses DESC;
```

Last verified: 2026-05-14 by Lens 3 sweep (Joanna)..

## Macro coverage status (Lens 1)

- Labels macro: **YES** — `stablecoin_metrics_automatic_labels.sql:31` premint-only elif (`katana`).
- Transfers macro: **YES** — `agg_chain_stablecoin_transfers.sql:290` celo/kaia/aptos/sei/katana/near branch.

Symmetric coverage; no asymmetry. Dim table uses chain-specific warehouse override (`snowflake_warehouse='KATANA'`).

## protocol_code hygiene closure (2026-05-26)

`/expand-stablecoin-universe katana` found full legacy-authority coverage (Phase 2 = 0 new rows; all 3 stablecoins AUSD/USDC/USDT + all 3 premint addresses already in the nextgen seed) and 0 emitted-data gaps (Phase 1.6 — all 3 contracts `in_legacy_meta + in_nextgen_seed` against `AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS` + per-chain tables). Phase 1.5 hygiene audit surfaced 3 `protocol_contracts` treasury rows carrying `protocol_code='unknown'`:

| contract_address | contract_type | protocol_code (before → after) | inference path |
|---|---|---|---|
| `0xa02318f858128c8d2048ef47171249e9b4a0deda` | treasury | `unknown` → `agora` | Rule H1.2 — linked-token (AUSD `0x00000000efe302…`) protocol inheritance |
| `0xc050b14efea76d16f4a06a16b3772e087237bd0c` | treasury | `unknown` → `agora` | Rule H1.2 — same |
| `0x7e9324083d984c019d4c503814a5ab76465411f6` | treasury | `unknown` → `agora` | Rule H1.2 — same |

All three are AUSD un-released-supply holders (parent = AUSD contract); AUSD's own token row carries `protocol_code='agora'`, so the treasury holders inherit it (HIGH confidence). Surrogate-affecting columns (`chain`, `vm_type`, `contract_address`) untouched — clean SCD2 attribute update per `models/dimensions/CLAUDE.md`.

**Cross-chain pattern:** `0xa02318f858128c8d2048ef47171249e9b4a0deda` is the same AUSD treasury address on **polygon**, also carrying `protocol_code='unknown'`. Run `/expand-stablecoin-universe polygon` to close the parallel gap (not done here — kept this PR single-chain for reviewability).

Phase 3 inline-literal scan: 0 actionable findings — both compiled consumers (`ez_katana_stablecoin_metrics_by_address_with_labels`, `fact_katana_stablecoin_transfers`) carry only sentinels (address-zero, `'system'`, `'market_maker'`, `'cex'`, `'katana'` chain tag) and table-driven premint subqueries. Katana is not in the macro's `{% if chain in ('ethereum','tron') %}` FDUSD branch.

Drift contribution: <TBD — populate after first Quality Hub round-trip>

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
