# Dim tables — unichain

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for unichain.

**Status:** Brand-new chain — no legacy authority, no nextgen seed coverage yet. Inventory anchored as forward-phase queue.

---

## Tables

**No legacy premint/bridge/contracts dim SQL files exist for unichain** in `models/staging/unichain/`. unichain is absent from the legacy stablecoin chain set entirely:

- Not in `macros/stablecoins/stablecoin_metrics_automatic_labels.sql`.
- Not in `macros/stablecoins/agg_chain_stablecoin_transfers.sql`.
- No `FACT_UNICHAIN_STABLECOIN_CONTRACTS` / `_PREMINT_ADDRESSES` / `_BRIDGE_ADDRESSES` in `PC_DBT_DB.PROD` (probed 2026-05-26).

| Table | Status |
|---|---|
| `fact_unichain_stablecoin_contracts` | NOT COMMITTED — no SQL file in `models/staging/unichain/` |
| `fact_unichain_stablecoin_premint_addresses` | NOT COMMITTED — no SQL file in `models/staging/unichain/` |
| `fact_unichain_stablecoin_bridge_addresses` | NOT COMMITTED — no SQL file in `models/staging/unichain/` |

## Per-contract breakdown

_No contracts registered._

unichain has zero rows in both `nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv` and `protocol_contracts_token_relationships_seed.csv` for `chain=unichain` as of 2026-05-26. The chain is registered (`chains_seed.csv`: `is_stablecoin_supported=TRUE`, `is_active=TRUE`, OP Stack L2, chain_id 130, Goldsky provider), but the stablecoin universe has not been seeded.

The `protocol_code='unichain'` rows that DO exist in `protocol_contracts_seed.csv` are the chain's L1 contracts on Ethereum (Standard Bridge, Batch Submitter, DisputeGameFactory) — infrastructure, not stablecoin universe. Those belong to `chain='ethereum'` rows and are unrelated to this inventory.

## Notes

unichain falls into the same "legacy never tracked it" bucket as provenance / a few other recently-onboarded chains — but unlike them, unichain has active nextgen Gold/Bronze fact tables, so the forward path is purely an additive seeding exercise, not a migration translation.

This means the canonical skill-translation pattern (`/expand-stablecoin-universe`) finds nothing to translate. Coverage must come entirely from the **Future phases** below (top-holder analysis, web research, bridge protocol enumeration). The skill is idempotent — re-runs against `unichain` will continue to no-op until either:

1. A legacy authority table appears (unlikely — legacy is read-only), OR
2. Seed rows are added via a different skill or manual PR (the expected path).

## Macro coverage status (Lens 1)

- Labels macro: **N/A** — unichain absent from `stablecoin_metrics_automatic_labels.sql` chain branches; no zeroing path.
- Transfers macro: **N/A** — unichain absent from `agg_chain_stablecoin_transfers.sql` chain branches.

No asymmetry to repair, no inline literals to surface — the chain is simply not in legacy's scope.

## Forward-phase queue

When unichain's stablecoin coverage is added (issue/PR TBD), the seeding should pass through:

1. **On-chain top-holder analysis** — query `GOLD.EVM.FACT_EVM_TOKEN_TRANSFERS` and `FACT_EVM_ADDRESS_BALANCES` for known stablecoin contracts deployed on unichain (verified present 2026-05-26: USDC at `0x078d782b760474a361dda0af3839290b0ef57ad6`, USDT0 at `0x9151434b16b9763660705744891fa906f660ecc5`) and surface top N holders by `balance_native`. See expand-stablecoin-universe SKILL.md "Future phases" #1 + GH issue [#5154](https://github.com/Artemis-xyz/dbt/issues/5154).
2. **Web research validation** — Circle transparency docs, block-explorer labels (uniscan.xyz), bridge protocol docs for canonical unichain bridges. See SKILL.md "Future phases" #2 + GH issue [#5155](https://github.com/Artemis-xyz/dbt/issues/5155).
3. **Bridge protocol enumeration** — sweep LayerZero V2, Wormhole, Stargate, CCIP, and unichain's own L1 Standard Bridge (`0x81014f44b0a345033bb2b3b21c7a1a308b35feea` on Ethereum L1) for stablecoin custody contracts. See SKILL.md "Future phases" #3 + GH issue [#5156](https://github.com/Artemis-xyz/dbt/issues/5156).

Until those phases are exercised, the chain's `_scrubbed` exclusion umbrella is empty by construction — every holder counts toward circulating supply, with no premint / treasury / bridge / peg-stability deductions.

## Snowflake source-of-truth queries

```sql
-- Confirm zero legacy authority (run 2026-05-26 → empty result)
SELECT table_name
FROM PC_DBT_DB.INFORMATION_SCHEMA.TABLES
WHERE table_schema = 'PROD'
  AND table_name IN (
    'FACT_UNICHAIN_STABLECOIN_CONTRACTS',
    'FACT_UNICHAIN_STABLECOIN_PREMINT_ADDRESSES',
    'FACT_UNICHAIN_STABLECOIN_BRIDGE_ADDRESSES'
  )
LIMIT 10;

-- Confirm zero nextgen coverage
SELECT 'stablecoin_tokens' AS bucket, COUNT(*) AS n
FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
WHERE chain='unichain' AND asset_class='stablecoin' AND contract_type='token' AND is_current=TRUE
UNION ALL
SELECT 'exclusion_eligible', COUNT(*) FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
WHERE chain='unichain' AND contract_type IN ('treasury','bridge','peg_stability_mechanism','premint') AND is_current=TRUE
UNION ALL
SELECT 'crosswalk_relationships', COUNT(*) FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS_TOKEN_RELATIONSHIPS
WHERE chain='unichain' AND (active_to IS NULL OR active_to > CURRENT_DATE);
```

Last verified: 2026-05-26 by `/expand-stablecoin-universe unichain` dry-of-necessity run (no proposed deltas).

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
- Skill: [`/expand-stablecoin-universe`](../../../../.claude/skills/expand-stablecoin-universe/SKILL.md)
