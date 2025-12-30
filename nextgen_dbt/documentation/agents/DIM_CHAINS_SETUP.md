# dim_chains Setup Guide

## Overview

Before implementing any chain pipeline, the chain must be added to the `dim_chains` dimension table. This provides the `artemis_chain_id` and `vm_type` that are required in all bronze layer models.

**Example:** This guide uses Kaia as an example, but the process is identical for all chains.

## Location

**Seed File:** `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv`

## Required Entry

Add a new row to `chains_seed.csv` with the following format:

```csv
<chain>,<vm_type>,<chain_id_format>,<chain_id_number>,<legacy_chain_agnostic_id>,<native_token_symbol>,<native_token_decimals>,<chain_type>,<chain_category>,<coingecko_id>,<wormhole_id>,<is_stablecoin_supported>,<is_bam_supported>,<is_expensive>,<is_testnet>,<is_active>,<added_by>
```

### Example: Kaia

```csv
kaia,evm,eip155,8217,eip155:8217,KLAY,18,layer-1,smart-contracts,klay-token,<wormhole_id>,TRUE,TRUE,FALSE,FALSE,TRUE,<added_by>
```

## Column Values

| Column | Example (Kaia) | Description | Notes |
|--------|----------------|-------------|-------|
| `chain` | `kaia` | Lowercase chain identifier | Must match chain name used throughout codebase |
| `vm_type` | `evm` | Virtual machine type | `evm`, `movevm`, `hypercore`, etc. |
| `chain_id_format` | `eip155` | Chain ID format | Usually `eip155` for EVM chains |
| `chain_id_number` | `8217` | Chain ID number | EIP-155 format number |
| `legacy_chain_agnostic_id` | `eip155:8217` | Legacy format | `{format}:{number}` |
| `native_token_symbol` | `KLAY` | Native token symbol | Uppercase |
| `native_token_decimals` | `18` | Token decimals | Usually 18 for EVM chains |
| `chain_type` | `layer-1` | Classification | `layer-1`, `layer-2`, etc. |
| `chain_category` | `smart-contracts` | Category | `smart-contracts`, `defi`, etc. |
| `coingecko_id` | `klay-token` | CoinGecko identifier | **Verify this is correct** |
| `wormhole_id` | `<TBD>` | Wormhole bridge ID | Check if chain has Wormhole support |
| `is_stablecoin_supported` | `TRUE` | Stablecoin support flag | |
| `is_bam_supported` | `TRUE` | BAM support flag | |
| `is_expensive` | `FALSE` | Expensive chain flag | |
| `is_testnet` | `FALSE` | Testnet flag | `TRUE` for testnets |
| `is_active` | `TRUE` | Active chain flag | |
| `added_by` | `<your_username>` | Your username | |

## Verification Steps

### 1. Add Entry to Seed

Edit `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv` and add the Kaia row.

### 2. Load Seed

```bash
cd nextgen_dbt
source ../venv/bin/activate
DBT_PROFILES_DIR=.. dbt seed --select chains_seed
```

### 3. Build Dimension

```bash
DBT_PROFILES_DIR=.. dbt run --select +dim_chains
```

**⚠️ IMPORTANT:** Do NOT use `--full-refresh` on `dim_chains` or its silver layer. This would lose SCD2 historical data.

### 4. Verify Entry

Query the dimension table (replace `<chain>` with your chain name):

```sql
select
    artemis_chain_id,
    chain,
    vm_type,
    chain_id_format,
    chain_id_number,
    legacy_chain_agnostic_id,
    native_token_symbol,
    is_current
from GOLD.CHAINS_METADATA.chains
where chain = '<chain>'
    and is_current = true;
```

**Expected Result:**
- One row with `is_current = true`
- `artemis_chain_id` is a deterministic hash (will be constant)
- All values match what you entered in the seed

### 5. Note the `artemis_chain_id`

The `artemis_chain_id` value will be used in all bronze layer models. You can reference it in SQL like:

```sql
select artemis_chain_id
from {{ ref("dim_chains") }}
where chain = '<chain>'
    and is_current = true
```

Or use a cross join pattern (as shown in bronze layer examples):

```sql
chain_assignment as (
    select
        artemis_chain_id,
        vm_type
    from {{ ref("dim_chains") }}
    where chain = '<chain>'
        and is_current = true
)
```

**Reference:** See `bronze_kaia_*.sql` files for implementation examples.

## Troubleshooting

### Entry Not Appearing

- Check that seed file was saved correctly
- Verify `dbt seed` ran without errors
- Check that `dbt run` completed successfully
- Query `BRONZE.CHAINS_METADATA.bronze_chains_metadata` to see if entry is there

### Multiple Rows with `is_current = true`

- This should not happen for a new entry
- If it does, check for duplicate entries in seed file
- Check SCD2 logic in silver layer

### Wrong `artemis_chain_id`

- `artemis_chain_id` is deterministic (hash of `chain` + `vm_type`)
- If it's wrong, the seed values are wrong
- Verify `chain = '<chain>'` and `vm_type = '<vm_type>'` exactly

## References

- Full documentation: `nextgen_dbt/models/dimensions/chains/README.md`
- Seed file: `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv`
- Gold model: `nextgen_dbt/models/dimensions/chains/gold/dim_chains.sql`

---

**Next Step:** Once your chain is in `dim_chains`, proceed with RAW layer implementation.

