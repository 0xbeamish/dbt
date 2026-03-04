# Migrate Chain to NextGen DBT

Add or migrate a blockchain to the nextgen medallion architecture in `nextgen_dbt/models/chains/evm/<chain>/<provider>/`.

> **Implementation reference**: `nextgen_dbt/documentation/agents/CHAIN_MIGRATION_GUIDE.md`
> Contains all provider-specific patterns (Dune, Flipside, Goldsky), code examples, and validation steps.

---

## Step 1: Scope

Confirm with the user:
1. **Chain name** (e.g., base, zksync, sonic)
2. **Provider** (flipside, dune, goldsky)
3. **Migration type:**
   - **New chain** — full setup from scratch (all steps)
   - **Legacy migration** — migrating from `models/staging/<chain>/` (includes legacy analysis)
   - **Adding fact types** — chain already exists in nextgen, adding new asset types (e.g., adding blocks to a chain that only has events + transactions). Skip Step 2 prerequisites (already done). Check `evm_chains_config.sql` for current `fact_types` and add the new ones.
4. **Asset types** (blocks, transactions, events, traces — most chains need all 4)

## Step 2: Prerequisites

Follow **Phase 0** of the migration guide:
- [ ] Create Snowflake warehouses (`NEXTGEN_{CHAIN}_SMALL`, `NEXTGEN_{CHAIN}_XL`)
- [ ] Add row to `chains_seed.csv` (see `DIM_CHAINS_SETUP.md` for field reference)
- [ ] Add entry to `macros/config/evm_chains_config.sql` (set `enabled: false`)
- [ ] Add directory config to `dbt_project.yml` with `+group: {chain}`
- [ ] Add group to `models/_groups.yml`

## Step 3: Legacy Analysis (migration only, skip for new chains)

If migrating from legacy:
- Read legacy models in `models/staging/<chain>/`
- Run `/chain-evaluation` prompt from `CHAIN_EVALUATION_PROMPT.md`
- Identify chain-specific conditionals in shared macros
- Document data gaps vs derivations

## Step 4: Implement Layers

Follow **Phases 1–4** of the migration guide. For each layer:

### RAW (Phase 1)
- Extract AS-IS from source. Type cast only. No renames, no LOWER().
- Provider-specific extraction patterns in guide.
- **Goldsky parquet discovery:** Before writing RAW, query the parquet to discover available columns and their native types:
  ```sql
  -- Discover all column keys
  SELECT DISTINCT f.key FROM LANDING_DATABASE.PROD_LANDING.RAW_{CHAIN}_{ASSET}_PARQUET, LATERAL FLATTEN(input => parquet_raw) f ORDER BY f.key;
  -- Check native VARIANT types (INTEGER vs VARCHAR matters for casting)
  SELECT parquet_raw:number, typeof(parquet_raw:number), parquet_raw:gas_used, typeof(parquet_raw:gas_used) FROM LANDING_DATABASE.PROD_LANDING.RAW_{CHAIN}_{ASSET}_PARQUET LIMIT 5;
  ```

### Bronze (Phase 2)
- ALL transformations: address normalization, hex conversions, timestamps, chain metadata, row hashing
- Provider-specific patterns (gas Gwei→Wei for Flipside, timezone for Dune, topics split for Goldsky)

### Silver (Phase 3)
- Most chains: disabled stub (`enabled=false`)
- Active Silver only for: Goldsky event enrichment, genesis transactions, multi-source UNION

### Gold (Phase 4)
- Thin SELECT using `gold_columns('evm', '{asset_type}')` macro
- No transformations

## Step 5: Schema & Config

- Create `schema.yml` in each layer directory (use `/update-schema-files` command)
- Create source definitions (`{chain}_sources.yml` in raw/)

## Step 6: Validate

Follow **Phase 7** of the migration guide:
```bash
# Compile check
dbt compile -s +gold_{chain}_blocks +gold_{chain}_transactions +gold_{chain}_events +gold_{chain}_traces

# UNION ALL compatibility
SELECT * FROM GOLD.ETHEREUM.fact_transactions UNION ALL SELECT * FROM GOLD.{CHAIN}.fact_transactions LIMIT 0;
```

## Step 6b: Add `compare_to_legacy` Tests (MANDATORY)

For every gold model where a legacy `FACT_*` table exists in `PC_DBT_DB.PROD`, add a `compare_to_legacy` test. This is **required**, not optional. See the "MANDATORY: Add `compare_to_legacy` Tests" section in the migration guide for the full procedure. Use Ethereum gold `schema.yml` as the canonical template.

```bash
# Check which legacy tables exist
snowsql -c artemis -q "SELECT table_name FROM PC_DBT_DB.INFORMATION_SCHEMA.TABLES WHERE table_schema='PROD' AND table_name LIKE 'FACT_{CHAIN_UPPER}_%' LIMIT 20;"

# Run the comparison tests after populating gold
dbt run --select group:{chain} --vars '{"test_mode": true}' --full-refresh
dbt test --select group:{chain} --vars '{"run_legacy_comparison": true}'
```

## Step 7: PR

Use `/make-pr` to create the pull request.

---

## Reference Chains

Pick the closest reference implementation to mirror. Discover available chains by provider:

```bash
# List all chains by provider
ls -d nextgen_dbt/models/chains/evm/*/flipside/ nextgen_dbt/models/chains/evm/*/goldsky/ nextgen_dbt/models/chains/evm/*/dune/ 2>/dev/null

# Check which fact types a reference chain has
ls nextgen_dbt/models/chains/evm/<reference>/<provider>/gold/

# Check chain config for architecture details (L1/L2, stack type)
grep -A10 "'<chain>'" nextgen_dbt/macros/config/evm_chains_config.sql
```

**Suggested starting points** (verify against actual implementations — these may evolve):

| Provider | Chain Type | Suggested Reference |
|----------|-----------|---------------------|
| Flipside | L1 | Ethereum |
| Flipside | L2 (OP Stack) | Optimism |
| Goldsky | L1 | Berachain or Story |
| Goldsky | L2 (OP Stack) | Ink |
| Goldsky | L2 (ZK) | Linea |
| Dune | L1 | Kaia |

For chain types not listed, find the closest match by provider + architecture in `evm_chains_config.sql`.

All reference implementations live in `nextgen_dbt/models/chains/evm/<chain>/<provider>/`.

## Reference Files

| File | Purpose |
|------|---------|
| `documentation/agents/CHAIN_MIGRATION_GUIDE.md` | Master implementation reference (all providers) |
| `documentation/agents/CHAIN_EVALUATION_PROMPT.md` | Pre-implementation legacy analysis |
| `documentation/agents/DIM_CHAINS_SETUP.md` | Chain seed field reference |
| `macros/config/gold_schema.sql` | Gold column definitions |
| `macros/sql_operations/build_evm_union_all_sql.sql` | Union macro |
