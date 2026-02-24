# Phase 01: Define Slim Gold Blocks Schema

## Status: ✅ COMPLETE
**Started:** 2026-02-20
**Completed:** 2026-02-20

## Summary

Update `macros/config/gold_schema.sql` to define the slim blocks schema — only columns that are universally meaningful across all EVM chains. Non-universal columns (blob fields, consensus mechanism fields, builder enrichment) are removed from the Gold schema and will be packed into `additional_chain_metadata` at Bronze (Phase 02).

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

| Column | Why it moves | VARIANT domain |
|--------|-------------|----------------|
| `blob_gas_used` | NULL for 17/21 chains (EIP-4844) | `blobs` |
| `excess_blob_gas` | NULL for 17/21 chains (EIP-4844) | `blobs` |
| `difficulty` | 0 post-merge for most chains, PoW consensus parameter | `consensus` |
| `total_difficulty` | NULL for several chains, deprecated PoW fork-choice metric | `consensus` |
| `mix_hash` | PoW proof / PoS prevRandao, zeroed post-merge on many chains | `consensus` |
| `sha3_uncles` | Constant hash post-merge, NULL for some chains | `consensus` |
| `uncle_blocks` | NULL/0 for 13/21 chains, PoW-era concept | `consensus` |
| `parent_beacon_block_root` | NULL for 17/21 chains (PoS beacon chain reference) | `consensus` |
| `withdrawals` | NULL for ~17/21 chains (PoS validator withdrawals, VARIANT array) | `consensus` |
| `withdrawals_root` | NULL for ~17/21 chains (Merkle root of withdrawals) | `consensus` |
| `requests_hash` | Not deployed on any chain (EIP-7685, Prague upgrade) | `consensus` |
| `builder_name` | Real only for Ethereum (MEV builder enrichment) | `builder_enrichment` |
| `builder_censors` | Real only for Ethereum | `builder_enrichment` |
| `builder_entity` | Real only for Ethereum | `builder_enrichment` |
| `builder_category` | Real only for Ethereum | `builder_enrichment` |

### `additional_chain_metadata` domain structure for blocks

Three EVM-standard domains group fields by purpose. Chain-specific domains sit as peers alongside.

**Domain design principles (from challenge round 2026-02-19):**
- **Semantic grouping over structural convenience.** `withdrawals` (VARIANT array) stays under `consensus` because it IS a consensus mechanism feature (PoS validator withdrawals). Domains group by meaning, not data type.
- **No synthetic defaults.** `builder_enrichment` domain only exists for Ethereum (real MEV builder data). Other chains omit the domain entirely — no fake `'Unknown'` values.
- **Only pack what exists.** `requests_hash` only included where the provider naturally sends it (ETH, BSC, Gnosis). Other chains omit the key. When Prague activates, real data flows in with zero schema changes.
- **`consensus` unifies PoW and PoS fields.** Both eras relate to the consensus mechanism. `difficulty` (PoW), `withdrawals` (PoS), and `mix_hash`/`prevRandao` (spans both) all belong under one domain.

```json
{
  "blobs": {
    "blob_gas_used": "<number>",
    "excess_blob_gas": "<number>"
  },
  "consensus": {
    "difficulty": "<number>",
    "total_difficulty": "<number>",
    "mix_hash": "<hash>",
    "sha3_uncles": "<hash>",
    "uncle_blocks": "<number>",
    "parent_beacon_block_root": "<hash>",
    "withdrawals": "<variant array>",
    "withdrawals_root": "<hash>",
    "requests_hash": "<hash>"
  },
  "builder_enrichment": {
    "builder_name": "<string>",
    "builder_censors": "<string>",
    "builder_entity": "<string>",
    "builder_category": "<string>"
  }
}
```

**Chain-specific domains** (peers at the same VARIANT level, NOT nested under EVM-standard domains):

| Domain | Chain | Fields | Why it's separate |
|--------|-------|--------|-------------------|
| `sequencer_data` | Arbitrum | `send_count`, `send_root` | Nitro sequencer extensions, not part of EVM spec |
| `c_chain_data` | Avalanche | `block_gas_cost`, `block_extra_data`, `ext_data_hash`, `ext_data_gas_used` | Coreth cross-chain extensions, not part of EVM spec |

The boundary: EVM-standard domains contain fields any EVM chain could have. Chain-specific domains contain proprietary extensions from that chain's client implementation.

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
