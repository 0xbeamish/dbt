---
name: setup-chain-prerequisites
description: Use when setting up seeds, config, dbt_project.yml, group definitions, and warehouse DDL for a new EVM chain before creating medallion models. Assumes chain metadata has been researched via /research-chain-metadata.
---

# Setup Chain Prerequisites

Set up all configuration and seed files required before creating medallion model files.

**Prerequisites:** Run `/research-chain-metadata` first to discover chain identity, tokens, and contracts.

## Arguments

- `chain` (required): Chain name (lowercase, e.g., `monad`)
- `provider` (required): `flipside`, `dune`, or `goldsky`

## Workflow

### Step 1: Chain Seed

Add a row to `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv`.

See `nextgen_dbt/documentation/agents/DIM_CHAINS_SETUP.md` for the 26-field reference.

Key fields — use values from `/research-chain-metadata` output:
- **Identity:** chain, vm_type (evm), chain_id_format (eip155), chain_id_reference, legacy_chain_agnostic_id (eip155:N)
- **Token:** native_token_symbol, native_token_decimals (18), gas_token_symbol, gas_token_decimals, coingecko_id, gas_token_coingecko_id
- **Architecture:** chain_type (layer-1/layer-2), chain_category (smart-contracts), tech_stack, da_layer, settlement_chain_id
- **Flags:** is_stablecoin_supported, is_bam_supported, is_expensive, is_testnet, is_active
- **Display:** display_name, block_explorer_url, added_by

### Step 2: Protocol Contracts (if discovered)

For each contract discovered by `/research-chain-metadata`:
1. Add row to `nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv`
2. If protocol_code doesn't exist in `nextgen_dbt/models/dimensions/protocols/seeds/protocols_seed.csv`, add it

### Step 3: evm_chains_config

Add entry to `nextgen_dbt/macros/config/evm_chains_config.sql`:

```python
{'name': '<chain>', 'model_ref': 'gold_<chain>', 'available_facts': [], 'enabled_facts': []}
```

Start with both `available_facts` and `enabled_facts` as empty lists. `available_facts` gets populated after Gold models are created by `/materialize-chain`. `enabled_facts` stays empty until `/configure-chain-for-combined-evm`.

### Step 4: dbt_project.yml

Add directory config under `models.artemis_nextgen.chains.evm` in `nextgen_dbt/dbt_project.yml`:

```yaml
<chain>:
  +group: <chain>
  +tags: ["<chain>"]
  <provider>:
    raw:
      +tags: ["staging"]
      +database: RAW
      +schema: <CHAIN_UPPER>
      +materialized: incremental
    bronze:
      +tags: ["intermediate"]
      +database: BRONZE
      +schema: <CHAIN_UPPER>
      +materialized: incremental
    silver:
      +tags: ["intermediate"]
      +database: SILVER
      +schema: <CHAIN_UPPER>
      +materialized: incremental
    gold:
      +tags: ["production", "observation"]
      +database: GOLD
      +schema: <CHAIN_UPPER>
      +materialized: incremental
```

### Step 5: Group Definition

Add to `nextgen_dbt/models/_groups.yml`:

```yaml
- name: <chain>
  owner:
    name: <author>
    email: <email>
```

### Step 6: Snowflake Warehouses

Tell the user to create warehouses (Claude cannot run DDL):

```sql
CREATE WAREHOUSE IF NOT EXISTS NEXTGEN_<CHAIN_UPPER>_XL
    WITH WAREHOUSE_SIZE='XLARGE' AUTO_SUSPEND=60 AUTO_RESUME=TRUE INITIALLY_SUSPENDED=TRUE;
CREATE WAREHOUSE IF NOT EXISTS NEXTGEN_<CHAIN_UPPER>_SMALL
    WITH WAREHOUSE_SIZE='SMALL' AUTO_SUSPEND=60 AUTO_RESUME=TRUE INITIALLY_SUSPENDED=TRUE;
```

Gate — do not proceed until warehouses exist. Ask user to confirm.

### Step 7: Summary

Report all changes made:
- chains_seed.csv: row added
- protocol_contracts_seed.csv: N rows added
- protocols_seed.csv: N rows added (if any)
- evm_chains_config.sql: entry added
- dbt_project.yml: directory config added
- _groups.yml: group added
- Warehouses: DDL provided, awaiting user creation

## Key Files

| File | Action |
|------|--------|
| `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv` | Add chain row |
| `nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv` | Add contract rows |
| `nextgen_dbt/models/dimensions/protocols/seeds/protocols_seed.csv` | Add protocol rows (if new) |
| `nextgen_dbt/macros/config/evm_chains_config.sql` | Add chain entry |
| `nextgen_dbt/dbt_project.yml` | Add directory config |
| `nextgen_dbt/models/_groups.yml` | Add group definition |
