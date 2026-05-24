# gold_chains_metadata Setup Guide

## Overview

Before implementing any chain pipeline, the chain must be added to the `gold_chains_metadata` dimension table (aliased as `chains`). This provides the `artemis_chain_id` and `vm_type` that are required in all bronze layer models.

**Example:** This guide uses Kaia (L1) and Abstract (L2) as examples to demonstrate both Layer 1 and Layer 2 chain setup.

## Location

**Seed File:** `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv`

## Required Entry

Add a new row to `chains_seed.csv` with the following format:

```csv
<chain>,<vm_type>,<chain_id_format>,<chain_id_reference>,<legacy_chain_agnostic_id>,<native_token_symbol>,<native_token_decimals>,<chain_type>,<chain_category>,<coingecko_id>,<wormhole_id>,<gas_token_symbol>,<gas_token_decimals>,<gas_token_coingecko_id>,<settlement_chain_id>,<tech_stack>,<da_layer>,<display_name>,<block_explorer_url>,<is_stablecoin_supported>,<is_bam_supported>,<is_expensive>,<is_testnet>,<is_active>,<added_by>,<enforced_token_decimals>
```

### Example: Kaia (Layer 1)

```csv
kaia,evm,eip155,8217,eip155:8217,KLAY,18,layer-1,smart-contracts,klay-token,13,KLAY,18,klay-token,,,klaytn,Kaia,https://scope.klaytn.com,TRUE,TRUE,FALSE,FALSE,TRUE,<added_by>,
```

### Example: Abstract (Layer 2)

```csv
abstract,evm,eip155,2741,eip155:2741,ETH,18,layer-2,smart-contracts,ethereum,,ETH,18,ethereum,1,zk-stack,ethereum,Abstract,https://abscan.org,TRUE,TRUE,FALSE,FALSE,TRUE,<added_by>,
```

**Key Differences for L2s:**
- `native_token_symbol` (Identity): May differ from `gas_token_symbol` (e.g., Abstract uses ETH for both, but other L2s may have different governance tokens)
- `gas_token_symbol`: Token actually used for gas payments (often ETH for L2s that settle to Ethereum)
- `settlement_chain_id`: Chain ID of the settlement layer (e.g., `1` for Ethereum)
- `tech_stack`: Technology stack identifier (e.g., `zk-stack`, `op-stack`, `arbitrum-nitro`)
- `da_layer`: Data availability layer (e.g., `ethereum`, `celestia`)

## Column Values

| Column | Example (Kaia L1) | Example (Abstract L2) | Description | Notes |
|--------|-------------------|----------------------|-------------|-------|
| **Chain Identity** ||||
| `chain` | `kaia` | `abstract` | Lowercase chain identifier | Must match chain name used throughout codebase |
| `vm_type` | `evm` | `evm` | Virtual machine type | `evm`, `movevm`, `hypercore`, etc. |
| `chain_id_format` | `eip155` | `eip155` | Chain ID format | Usually `eip155` for EVM chains |
| `chain_id_reference` | `8217` | `2741` | CAIP-2 reference (VARCHAR) | EIP-155 number for EVM chains; string ID for Cosmos (e.g., 'pio-mainnet-1') |
| `legacy_chain_agnostic_id` | `eip155:8217` | `eip155:2741` | Legacy format | `{format}:{number}` |
| `native_token_symbol` | `KLAY` | `ETH` | Chain identity token symbol | Governance/identity token (uppercase) |
| `native_token_decimals` | `18` | `18` | Token decimals | Usually 18 for EVM chains |
| `chain_type` | `layer-1` | `layer-2` | Classification | `layer-1`, `layer-2`, etc. |
| `chain_category` | `smart-contracts` | `smart-contracts` | Category | `smart-contracts`, `defi`, etc. |
| `coingecko_id` | `klay-token` | `ethereum` | CoinGecko ID (Identity) | For pricing ecosystem tokens |
| `wormhole_id` | `13` | `` | Wormhole bridge ID | Leave empty if not supported |
| **Gas Token (Utility)** ||||
| `gas_token_symbol` | `KLAY` | `ETH` | Gas token symbol | Token actually burned for gas (uppercase) |
| `gas_token_decimals` | `18` | `18` | Gas token decimals | Usually 18 for EVM chains |
| `gas_token_coingecko_id` | `klay-token` | `ethereum` | CoinGecko ID (Utility) | For pricing gas fees |
| **Settlement & Topology** ||||
| `settlement_chain_id` | `` | `1` | Settlement chain ID (VARCHAR) | Chain ID this chain settles to (empty for L1s) |
| `tech_stack` | `` | `zk-stack` | Technology stack | `zk-stack`, `op-stack`, `arbitrum-nitro`, etc. |
| `da_layer` | `` | `ethereum` | Data availability layer | `ethereum`, `celestia`, etc. |
| **Display & Metadata** ||||
| `display_name` | `Kaia` | `Abstract` | Display name | Clean formatting for dashboards |
| `block_explorer_url` | `https://scope.klaytn.com` | `https://abscan.org` | Block explorer URL | Full URL with protocol |
| **Flags** ||||
| `is_stablecoin_supported` | `TRUE` | `TRUE` | Stablecoin support flag | |
| `is_bam_supported` | `TRUE` | `TRUE` | BAM support flag | |
| `is_expensive` | `FALSE` | `FALSE` | Expensive chain flag | |
| `is_testnet` | `FALSE` | `FALSE` | Testnet flag | `TRUE` for testnets |
| `is_active` | `TRUE` | `TRUE` | Active chain flag | |
| `added_by` | `<your_username>` | `<your_username>` | Your username | |
| `enforced_token_decimals` | `` | `` | Optional decimal override | Leave empty unless the chain requires it |

### L1 vs L2 Field Population Guide

**For Layer 1 Chains:**
- `native_token_symbol` = `gas_token_symbol` (same token)
- `coingecko_id` = `gas_token_coingecko_id` (same token)
- `settlement_chain_id` = **empty** (no settlement layer)
- `tech_stack` = **empty** or chain-specific stack name
- `da_layer` = **empty** (L1s have their own DA)

**For Layer 2 Chains:**
- `native_token_symbol` = Chain identity token (may differ from gas token)
- `gas_token_symbol` = Token used for gas (often ETH for Ethereum L2s)
- `settlement_chain_id` = Chain ID of settlement layer (e.g., `1` for Ethereum)
- `tech_stack` = Technology stack identifier (required)
- `da_layer` = Data availability layer (e.g., `ethereum`, `celestia`)
- `coingecko_id` = Identity token CoinGecko ID (for ecosystem tokens)
- `gas_token_coingecko_id` = Gas token CoinGecko ID (for gas fee pricing)

**Reference:** See `documentation/archive/evm_architecture_migration_l2_guide.md` for detailed guidance on L2 architecture fields.

## Verification Steps

### 1. Add Entry to Seed

Edit `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv` and add the Kaia row.

### 2. Load Seed

```bash
cd ~/dbt/nextgen_dbt
source ../syncenv
dbt seed --select chains_seed
```

### 3. Build Dimension

```bash
dbt run --select +gold_chains_metadata
```

**⚠️ IMPORTANT:** Do NOT use `--full-refresh` on `gold_chains_metadata` or its silver layer. This would lose SCD2 historical data. The model has protection: `full_refresh=var("allow_full_refresh_protected", false)`.

### 4. Verify Entry

Query the dimension table (replace `<chain>` with your chain name):

```sql
select
    chain,
    artemis_chain_id,
    vm_type,
    chain_id_format,
    chain_id_reference,
    legacy_chain_agnostic_id,
    native_token_symbol,
    gas_token_symbol,
    settlement_chain_id,
    tech_stack,
    display_name,
    is_current
from GOLD.CHAINS_METADATA.chains
where chain = '<chain>'
    and is_current = true;
```

**Note:** The table is `gold_chains_metadata` but is aliased as `chains` in the database.

**Expected Result:**
- One row with `is_current = true`
- `artemis_chain_id` is a deterministic hash (will be constant)
- All values match what you entered in the seed
- For L2s: `settlement_chain_id` should reference a valid chain (e.g., `1` for Ethereum)
- For L2s: `gas_token_symbol` and `gas_token_coingecko_id` should be populated

### 5. Note the `artemis_chain_id`

The `artemis_chain_id` value will be used in all bronze layer models. You can reference it in SQL like:

```sql
select artemis_chain_id
from {{ ref("gold_chains_metadata") }}
where chain = '<chain>'
    and is_current = true
```

Or use a cross join pattern (as shown in bronze layer examples):

```sql
chain_assignment as (
    select
        chain,
        artemis_chain_id,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = '<chain>'
        and is_current = true
)
```

**Reference:** See `bronze_kaia_*.sql` or `bronze_abstract_*.sql` files for implementation examples.

## Troubleshooting

### Entry Not Appearing

- Check that seed file was saved correctly
- Verify `dbt seed` ran without errors
- Check that `dbt run` completed successfully
- Query `GOLD.CHAINS_METADATA.chains` to see if entry is there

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
- Gold model: `nextgen_dbt/models/dimensions/chains/gold/gold_chains_metadata.sql`
- L2 Architecture Guide: `nextgen_dbt/documentation/archive/evm_architecture_migration_l2_guide.md`

---

**Next Step:** Once your chain is in `gold_chains_metadata`, proceed with RAW layer implementation.

