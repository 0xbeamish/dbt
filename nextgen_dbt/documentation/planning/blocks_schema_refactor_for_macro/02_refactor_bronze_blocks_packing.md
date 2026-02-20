# Phase 02: Refactor Bronze Blocks — Pack Non-Universal Columns into `additional_chain_metadata`

## Status: ✅ COMPLETE
**Started:** 2026-02-20
**Completed:** 2026-02-20

## Summary

Update all 22 Bronze blocks models to pack non-universal columns (blob fields, consensus mechanism fields, builder enrichment) into `additional_chain_metadata` VARIANT domains. After this phase, Bronze blocks output the slim column set + a richer `additional_chain_metadata`, enabling Gold to adopt the `gold_columns()` macro.

## Current State

Bronze blocks models output non-universal columns as top-level columns. Gold then either:
- Passes them through (if Bronze has them)
- NULL-pads them (if Bronze doesn't)
- Hardcodes defaults (builder fields)

This means Gold has chain-specific expressions, blocking macro adoption.

## Target State

Bronze blocks models pack non-universal columns into `additional_chain_metadata` using domain keys. Gold receives only universal columns + the VARIANT.

## Chain-by-Chain Inventory

### Columns to pack per chain

Based on the detailed inventory, here is what each chain's Bronze model currently outputs that must move into `additional_chain_metadata`:

#### Flipside chains (7): Ethereum, Arbitrum, Avalanche, BSC, Polygon, Optimism, Gnosis

| Column | ETH | ARB | AVAX | BSC | POLY | OP | GNO |
|--------|-----|-----|------|-----|------|-----|-----|
| blob_gas_used | Real | NULL | NULL | NULL-pad@Gold | NULL | NULL | NULL |
| excess_blob_gas | Real | NULL | NULL | NULL-pad@Gold | NULL | NULL | NULL |
| parent_beacon_block_root | Real | NULL | NULL | NULL | NULL | NULL | NULL |
| withdrawals | Real | NULL | NULL | NULL | NULL | NULL | NULL |
| withdrawals_root | Real | NULL | NULL | NULL | NULL | NULL | NULL |
| requests_hash | NULL | NULL | NULL | NULL | NULL | NULL | NULL |
| mix_hash | Real | Real | Real | Real | Real | Real | Real |
| difficulty | Real | Real | Real | Real | Real | Real | Real |
| total_difficulty | Real | Real | Real | Real | Real | Real | Real |
| sha3_uncles | Real | Real | Real | Real | Real | Real | Real |
| uncle_blocks | Real | Real | Real | NULL | Real | NULL | Real |
| builder_* | Real (enriched) | Hardcoded@Gold | Hardcoded@Gold | Hardcoded@Gold | Hardcoded@Gold | Hardcoded@Gold | Hardcoded@Gold |

#### Goldsky chains (11): Abstract, Berachain, Celo, Hyperevm, Ink, Linea, Plasma, Soneium, Story, Tempo, Worldchain, Unichain

| Column | Key patterns |
|--------|-------------|
| blob_gas_used | Berachain: real. All others: NULL or not in parquet |
| excess_blob_gas | Berachain: real. All others: NULL |
| parent_beacon_block_root | Berachain, Story: real. All others: NULL |
| withdrawals/root | Berachain, Story: real. All others: NULL |
| requests_hash | ALL: NULL |
| mix_hash | ALL: NULL (not in Goldsky parquet) |
| difficulty | ALL: real (may be 0) |
| total_difficulty | Story, Unichain: NULL. All others: real or 0 |
| sha3_uncles | Most: real (constant hash). Some: NULL |
| uncle_blocks | Most: NULL or 0 |
| builder_* | ALL: hardcoded at Gold |

#### Dune chains (3): Kaia, Sei, Monad

| Column | Key patterns |
|--------|-------------|
| blob_gas_used | Monad: real. Kaia, Sei: NULL |
| parent_beacon_block_root | Monad: real. Kaia, Sei: NULL |
| withdrawals/root | Monad: real. Kaia, Sei: NULL |
| mix_hash | ALL: NULL (Dune doesn't provide) |
| difficulty | ALL: NULL (Dune doesn't provide) |
| total_difficulty | ALL: NULL |
| sha3_uncles | ALL: NULL (Dune doesn't provide) |
| uncle_blocks | ALL: NULL |
| builder_* | ALL: hardcoded at Gold |

## Implementation Pattern

For each Bronze blocks model, the change follows this pattern:

### Before (current — non-universal columns as top-level)

```sql
select
    block_number,
    block_hash,
    ...
    gas_used,
    gas_limit,
    base_fee_per_gas,
    blob_gas_used,           -- Sometimes NULL, sometimes real
    excess_blob_gas,         -- Sometimes NULL, sometimes real
    difficulty,              -- Sometimes 0, sometimes real
    ...
    null::variant as additional_chain_metadata,  -- Or existing chain-specific domains
    ...
```

### After (non-universal columns packed into VARIANT)

```sql
select
    block_number,
    block_hash,
    ...
    gas_used,
    gas_limit,
    base_fee_per_gas,
    -- Non-universal columns packed into additional_chain_metadata
    object_construct_keep_null(
        'blobs', object_construct_keep_null(
            'blob_gas_used', blob_gas_used,
            'excess_blob_gas', excess_blob_gas
        ),
        'consensus', object_construct_keep_null(
            'difficulty', difficulty,
            'total_difficulty', total_difficulty,
            'mix_hash', mix_hash,
            'sha3_uncles', sha3_uncles,
            'uncle_blocks', uncle_blocks,
            'parent_beacon_block_root', parent_beacon_block_root,
            'withdrawals', withdrawals,
            'withdrawals_root', withdrawals_root,
            'requests_hash', requests_hash
        ),
        'builder_enrichment', object_construct_keep_null(
            'builder_name', builder_name,
            'builder_censors', builder_censors,
            'builder_entity', builder_entity,
            'builder_category', builder_category
        ),
        ... existing chain-specific domains (sequencer_data, c_chain_data, etc.)
    ) as additional_chain_metadata,
    ...
```

### Special cases

**Ethereum:** Builder enrichment is real (from `ethereum_builder_tags` seed lookup at Bronze). Pack the enriched values into `builder_enrichment` domain. This is the ONLY chain with real builder data.

**All other 20 chains:** Do NOT include `builder_enrichment` domain at all. No fake `'Unknown'` defaults. If a chain adds builder enrichment later, they add the domain at Bronze then.

**Chains with existing `additional_chain_metadata` domains:**
- **Arbitrum:** Already has `sequencer_data` domain (send_count, send_root). ADD the new EVM-standard domains alongside as peers.
- **Avalanche:** Already has `c_chain_data` domain (block_gas_cost, block_extra_data, ext_data_hash, ext_data_gas_used). ADD the new EVM-standard domains alongside as peers.
- **Other chains with `null::variant`:** Replace `null::variant` with the packed object.

**Columns that don't exist in Bronze:** If a Bronze model doesn't have `blob_gas_used` (because the provider doesn't include it), do NOT NULL-pad it — simply omit it from the VARIANT domain. `object_construct_keep_null` will include keys with NULL values for columns that exist but are NULL; missing columns just won't have a key. This matches the transaction/events pattern.

**`requests_hash`:** Only include in the `consensus` domain where the provider naturally sends it (ETH, BSC, Gnosis have it flowing through RAW→Bronze). For the other 18 chains where providers don't send this field, omit the key entirely. When Prague (EIP-7685) activates and providers start sending real data, it flows in automatically with zero schema changes.

## source_row_hash Impact

Moving columns from top-level to VARIANT changes the Bronze output schema. The `source_row_hash` should:
- **Continue hashing the same source fields** — the raw values being hashed don't change, just their output location
- **NOT hash `additional_chain_metadata`** — this is already the convention (metadata VARIANT is never hashed)

If the hash computation currently references any of the moved columns by their top-level name, verify the reference still works. In most cases, the hash references the raw source values (before packing), so no change is needed.

## Rollout Consideration

This is a schema change to Bronze. Existing incremental Bronze data has the old column set. After merging:

- **Option A (recommended):** `--full-refresh` on Bronze blocks for all chains. Since blocks are relatively small tables (millions of rows, not billions), this is fast. The VARIANT repacking takes effect on all rows.
- **Option B:** Let incremental catches handle it. New rows get the new schema; old rows retain the old schema. This creates schema inconsistency in the table until all rows are refreshed. Not recommended.

## Files to Modify (22 Bronze blocks models)

| # | Chain | Provider | File |
|---|-------|----------|------|
| 1 | Ethereum | Flipside | `ethereum/flipside/bronze/bronze_ethereum_blocks.sql` |
| 2 | Arbitrum | Flipside | `arbitrum/flipside/bronze/bronze_arbitrum_blocks.sql` |
| 3 | Avalanche | Flipside | `avalanche/flipside/bronze/bronze_avalanche_blocks.sql` |
| 4 | BSC | Flipside | `bsc/flipside/bronze/bronze_bsc_blocks.sql` |
| 5 | Polygon | Flipside | `polygon/flipside/bronze/bronze_polygon_blocks.sql` |
| 6 | Optimism | Flipside | `optimism/flipside/bronze/bronze_optimism_blocks.sql` |
| 7 | Gnosis | Flipside | `gnosis/flipside/bronze/bronze_gnosis_blocks.sql` |
| 8 | Abstract | Goldsky | `abstract/goldsky/bronze/bronze_abstract_blocks.sql` |
| 9 | Berachain | Goldsky | `berachain/goldsky/bronze/bronze_berachain_blocks.sql` |
| 10 | Celo | Goldsky | `celo/goldsky/bronze/bronze_celo_blocks.sql` |
| 11 | Hyperevm | Goldsky | `hyperevm/goldsky/bronze/bronze_hyperevm_blocks.sql` |
| 12 | Ink | Goldsky | `ink/goldsky/bronze/bronze_ink_blocks.sql` |
| 13 | Linea | Goldsky | `linea/goldsky/bronze/bronze_linea_blocks.sql` |
| 14 | Plasma | Goldsky | `plasma/goldsky/bronze/bronze_plasma_blocks.sql` |
| 15 | Soneium | Goldsky | `soneium/goldsky/bronze/bronze_soneium_blocks.sql` |
| 16 | Story | Goldsky | `story/goldsky/bronze/bronze_story_blocks.sql` |
| 17 | Tempo | Goldsky | `tempo/goldsky/bronze/bronze_tempo_blocks.sql` |
| 18 | Unichain | Goldsky | `unichain/goldsky/bronze/bronze_unichain_blocks.sql` |
| 19 | Worldchain | Goldsky | `worldchain/goldsky/bronze/bronze_worldchain_blocks.sql` |
| 20 | Kaia | Dune | `kaia/dune/bronze/bronze_kaia_blocks.sql` |
| 21 | Sei | Dune | `sei/dune/bronze/bronze_sei_blocks.sql` |
| 22 | Monad | Dune | `monad/dune/bronze/bronze_monad_blocks.sql` |

## Acceptance Criteria

- [ ] All 21 Bronze blocks models output the slim column set + `additional_chain_metadata` VARIANT
- [ ] Non-universal columns packed into appropriate domains (blobs, consensus, builder_enrichment)
- [ ] Existing chain-specific domains preserved as peers (Arbitrum sequencer_data, Avalanche c_chain_data)
- [ ] `source_row_hash` computation unchanged (hashes raw values, not VARIANT)
- [ ] Builder enrichment: Ethereum has real values inside `builder_enrichment` domain; all other 20 chains have NO builder_enrichment domain (no fake defaults)
- [ ] `requests_hash` only included where provider sends it (ETH, BSC, Gnosis); omitted for other 18 chains
- [ ] No NULL-padding at Bronze — omit keys that don't exist in source, include keys with NULL values for columns that exist but are NULL
- [ ] Bronze schema.yml updated for all modified models

## Test Plan

- [ ] `dbt compile -s bronze_ethereum_blocks` — verify compiled SQL has `object_construct_keep_null` with all domains
- [ ] `dbt compile -s bronze_arbitrum_blocks` — verify sequencer_data domain preserved alongside new domains
- [ ] `dbt compile -s bronze_avalanche_blocks` — verify c_chain_data domain preserved alongside new domains
- [ ] `dbt compile -s bronze_kaia_blocks` — verify Dune chain handles missing columns (no keys for missing fields)
- [ ] After `--full-refresh`: query `additional_chain_metadata:blobs:blob_gas_used` on Ethereum — should return real values
- [ ] After `--full-refresh`: query `additional_chain_metadata:consensus:difficulty` on Arbitrum — should return real values
- [ ] After `--full-refresh`: query `additional_chain_metadata:consensus:withdrawals` on Ethereum — should return VARIANT array
- [ ] After `--full-refresh`: query `additional_chain_metadata:builder_enrichment:builder_name` on Ethereum — should return real builder names (not 'Unknown')
- [ ] After `--full-refresh`: verify Arbitrum has NO `builder_enrichment` key in additional_chain_metadata

## Documentation Updates

- [ ] Update Bronze schema.yml for all 21 chains (column removals + additional_chain_metadata description)
- [ ] Update `additional_chain_metadata` domain inventory in `unified_evm_architecture_evaluation.md`
