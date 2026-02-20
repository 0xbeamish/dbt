# Phase 01: Define Slim Gold Blocks Schema

## Summary

Update `macros/config/gold_schema.sql` to define the slim blocks schema — only columns that are universally meaningful across all EVM chains. Non-universal columns (blob fields, PoW artifacts, post-merge extensions, builder enrichment) are removed from the Gold schema and will be packed into `additional_chain_metadata` at Bronze (Phase 02).

## Current State

The blocks schema in `gold_schema.sql` has **42 columns**, including:
- 17 columns that are NULL-padded or hardcoded for the majority of chains
- 4 builder enrichment columns (real only for Ethereum, hardcoded for 20 chains)
- 6 PoW-era fields (zeroed/meaningless post-merge for most chains)
- 5 post-merge/EIP fields (NULL for most non-Ethereum chains)
- 2 blob gas fields (NULL for ~17 of 21 chains)

## Target State

Slim blocks schema with **~25 universal columns** + `additional_chain_metadata` VARIANT:

### Columns that STAY (universal across all EVM chains)

```
-- Block identity (4)
block_number, block_hash, block_timestamp, block_date

-- Block metrics (2)
transaction_count, size

-- Block producer (1)
miner

-- Block header — universally present (4)
extra_data, parent_hash, logs_bloom, nonce

-- Gas economics (3)
gas_used, gas_limit, base_fee_per_gas

-- State proofs (3)
receipts_root, state_root, transactions_root

-- Computed metrics (1)
block_burn

-- Chain-specific data (1)
additional_chain_metadata

-- Chain metadata (3)
artemis_chain_id, chain, vm_type

-- Operational (4)
source_system, ingested_at, current_timestamp::timestamp_ntz as updated_at, source_row_hash
```

**Total: 26 columns**

### Columns that MOVE to `additional_chain_metadata` (packed at Bronze)

| Column | Why it moves | Proposed VARIANT domain |
|--------|-------------|------------------------|
| `blob_gas_used` | NULL for 17/21 chains (EIP-4844) | `blobs` |
| `excess_blob_gas` | NULL for 17/21 chains (EIP-4844) | `blobs` |
| `parent_beacon_block_root` | NULL for 17/21 chains (post-Dencun) | `consensus` |
| `withdrawals` | NULL for ~17/21 chains (PoS only) | `consensus` |
| `withdrawals_root` | NULL for ~17/21 chains (PoS only) | `consensus` |
| `requests_hash` | NULL for 21/21 chains (EIP-7685, not deployed) | `consensus` |
| `mix_hash` | Zeroed post-merge, NULL for many chains | `pow_legacy` |
| `difficulty` | 0 post-merge for most chains | `pow_legacy` |
| `total_difficulty` | NULL for several chains, deprecated concept | `pow_legacy` |
| `sha3_uncles` | Constant hash post-merge, NULL for some | `pow_legacy` |
| `uncle_blocks` | NULL/0 for 13/21 chains | `pow_legacy` |
| `builder_name` | Hardcoded 'Unknown' for 20/21 chains | `builder_enrichment` |
| `builder_censors` | Hardcoded 'Non-Censoring' for 20/21 chains | `builder_enrichment` |
| `builder_entity` | Hardcoded 'Unknown' for 20/21 chains | `builder_enrichment` |
| `builder_category` | Hardcoded 'Block Proposer' for 20/21 chains | `builder_enrichment` |

### Proposed `additional_chain_metadata` domain structure for blocks

```json
{
  "blobs": {
    "blob_gas_used": <number>,
    "excess_blob_gas": <number>
  },
  "consensus": {
    "parent_beacon_block_root": "<hash>",
    "withdrawals": <variant>,
    "withdrawals_root": "<hash>",
    "requests_hash": "<hash>"
  },
  "pow_legacy": {
    "mix_hash": "<hash>",
    "difficulty": <number>,
    "total_difficulty": <number>,
    "sha3_uncles": "<hash>",
    "uncle_blocks": <number>
  },
  "builder_enrichment": {
    "builder_name": "<string>",
    "builder_censors": "<string>",
    "builder_entity": "<string>",
    "builder_category": "<string>"
  },
  ... (existing chain-specific domains like Arbitrum's sequencer_data, Avalanche's c_chain_data)
}
```

## Changes Required

### File: `macros/config/gold_schema.sql`

Replace the `blocks` array with the slim 26-column schema. The removed columns will be accessible via `additional_chain_metadata` VARIANT extraction.

## Acceptance Criteria

- [ ] `gold_schema.sql` blocks array has exactly 26 entries
- [ ] All universal columns are present
- [ ] No NULL-padded or chain-specific columns in the list
- [ ] `additional_chain_metadata` is in the list (VARIANT passthrough)
- [ ] `current_timestamp::timestamp_ntz as updated_at` expression is in the list
- [ ] Domain structure documented in code comments

## Test Plan

- Compile check: `dbt compile -s gold_ethereum_blocks` should fail (Gold still has old schema). This is expected — Phase 02 fixes Bronze, Phase 03 fixes Gold.
- Schema validation: manual review of the 26-column list against the "earn its place" analysis.

## Documentation Updates

- Update `l1_fee_gold_schema_analysis.md` to reference the blocks refactor
- Add blocks domain structure to the `additional_chain_metadata` domain inventory section of `unified_evm_architecture_evaluation.md`
