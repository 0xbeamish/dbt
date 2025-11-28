## Stablecoin Contract Metadata Review

### 1. Why this matters
- `fact_*_stablecoin_contracts` models (e.g., BSC, Monad) are hand-written `values()` blocks that enumerate every stablecoin address, decimals, Coingecko id, etc.
- The pattern repeats for every chain (20+ instances today); each lives in a silo even though the data represents the same conceptual entity: **contract metadata**.
- Downstream assets (stablecoin balances, transfers, agg breakdowns, Dagster jobs) read these tables implicitly, so any omission or typo silently propagates until a prod test fails.

### 2. Current approach (per-chain `values()` tables)
```sql
select symbol, contract_address, num_decimals, coingecko_id, initial_supply
from (
    values
        ('USDT', '0x55d398326f...', 18, 'tether', 0),
        ...
) as results(...)
```
**Pros**
- Fast to bootstrap a new chain (copy/paste, tweak addresses).
- No cross-chain dependencies; anyone can publish a chain-specific PR.

**Cons / risks**
- ❌ **Drift**: Symbols, decimals, or Coingecko IDs diverge by chain because each file is maintained separately.
- ❌ **Duplication**: Same metadata repeated in dozens of files; bulk edits (rename symbols, change decimals) require N updates.
- ❌ **Limited validation**: No centralized tests ensure every contract exists once, belongs to a chain, or matches canonical metadata.
- ❌ **No lineage**: Analysts can’t discover “all stablecoin contracts” without unioning every fact table manually.
- ❌ **Difficult upgrades**: Moving a contract from “pilot” to “prod” requires editing multiple models and keeping Dagster selections in sync.

### 3. Existing metadata primitives we can leverage
- `dim_all_addresses_labeled_gold`, `dim_<chain>_contract_addresses`, `dim_chain_id_mapping`, `stablecoin_contract_bridged_metadata.csv`, etc. Already hold authoritative address → metadata mappings.
- The stablecoin metrics macro (`stablecoin_metrics_automatic_labels`) ultimately joins `dim_all_addresses_labeled_gold`, proving the data model expects a global address catalog.
- Seeds (e.g., `stablecoin_metadata`, `stablecoin_contract_bridged_metadata`) show we already maintain CSV‑driven metadata for other dimensions.

### 4. Recommended target state
1. **Central metadata table/seed**
   - Create `seeds/stablecoin_contracts.csv` (or use an existing `stablecoin_metadata` table) with columns:
     - `chain`, `chain_id` (links to `chain_agnostic_ids`)
     - `contract_address`, `symbol`, `num_decimals`, `coingecko_id`, `initial_supply`, `status`, `notes`, `source`
   - Seed -> `dim_stablecoin_contracts` model that exposes the metadata for all chains.
2. **Macro-generated per-chain models**
   - Replace each `fact_<chain>_stablecoin_contracts.sql` with a thin wrapper:
     ```jinja
     {{ config(materialized="table") }}
     select * from {{ ref("dim_stablecoin_contracts") }}
     where chain = 'bsc'
     ```
   - Optionally provide a helper macro `stablecoin_contracts(chain)` to keep the API consistent.
3. **Master address integration**
   - Ensure `dim_stablecoin_contracts` also writes to / references `dim_all_addresses_labeled_gold` so contracts inherit labels, entity ids, etc.
   - Consider a unified `dim_contracts` table keyed by chain + address + classifications (token type, decimals, coingecko id, etc.) with `stablecoin` as a subtype. Stablecoin fact tables would then be simple views over that dim.
4. **Governance + workflow**
   - Single PR per new stablecoin: update the metadata seed/dim, run `dbt seed && dbt build --select dim_stablecoin_contracts`.
   - Add schema tests (`unique` on chain+contract, not_null on decimals, etc.) so issues are caught in CI.

### 5. Transition path
1. **Inventory** existing `fact_*_stablecoin_contracts` to confirm columns match (some add `is_active`, others do not). Normalize to a superset schema before extraction.
2. **Author the central seed/dim**, populate it by unioning all current `values()` blocks.
3. **Backfill tests** for the new dim (unique, referential integrity to `chain_agnostic_ids`, optional Coingecko id format checks).
4. **Incrementally migrate chains**:
   - For each chain, replace the `values()` model with a select from the dim (keeping the same materialization to avoid downstream churn).
   - Add a deprecation warning if anyone tries to edit the old files directly.
5. **Finalize** by removing duplicate per-chain CSV logic once all chains point to the metadata-driven table.

### 6. Longer-term improvements
- Move toward a **master address registry** (`dim_addresses`) that includes:
  - Address-level attributes (type, token metadata, decimals, symbol, project linkage).
  - Chain-agnostic IDs for cross-chain normalization.
  - Tags (stablecoin, bridge, liquidity pool, etc.).
- Drive all contract-centric fact models (stablecoin, lending markets, DEX pools) from that registry instead of bespoke lists.
- Automate ingestion from upstream sources (on-chain queries, Coingecko, protocol manifests) so the metadata stays fresh without manual edits.

### 7. Action items
1. Stand up `dim_stablecoin_contracts` (metadata seed + model + tests).
2. Replace per-chain `values()` models with filtered selects.
3. Add CI enforcement (fail builds if a `values()` block persists or a contract exists off-metadata).
4. Kick off a broader initiative to define the master contract/address dimension and align other domains (bridges, DEXes, lending) on it.

Centralizing these contract attributes will eliminate the siloed maintenance burden, improve data quality, and make onboarding new chains and assets a metadata exercise rather than 20+ SQL edits.

