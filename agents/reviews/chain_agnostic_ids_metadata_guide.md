## Updating `chain_agnostic_ids` Metadata Early

This guide documents how the `seeds/chain_agnostic_ids.csv` seed fans out through the dbt project, why it must be updated **before** new chains are enabled, and what to watch out for when modifying the seed schema.

---

### 1. Why this seed is critical
- It is the **single source of truth** for `chain` → `chain_agnostic_id` mappings, which power stablecoin aggregation, bridge flows, and any macro that needs canonical IDs (`eip155`, `solana:`, etc.).
- Downstream models assume every chain emitting data already exists in this seed. If a chain is missing, we generate null `chain_id`/`asset_id` values and downstream dbt tests fail (see the recent `monad` incident).
- Because the seed is referenced in both models and macros, omissions surface across multiple jobs (stablecoin breakdowns, fact transfers, Dagster asset groups).

---

### 2. Data flow: from seed to production tables
1. **Seed file** – `seeds/chain_agnostic_ids.csv`.
2. **dbt seed** – `dbt seed --select chain_agnostic_ids` materializes it into Snowflake (database/schema defined in `dbt_project.yml` seeds block).
3. **Core consumers**:
   - `models/dimensions/dim_chain_id_mapping.sql` joins the seed with other chain-id datasets and exposes `chain_agnostic_id` to analytics users.
   - Standard 8d737a18 macros (`macros/standard_8d737a18_*`) join `{{ ref("chain_agnostic_ids") }}` to stamp `chain_id`/`asset_id` values for transfers, traces, stablecoin balances, etc.
   - Staging models under `models/staging/standard_8d737a18/` (e.g., `fact_*_transfers_standard_8d737a18.sql`, `agg_daily_stablecoin_breakdown_*_silver.sql`) left join the seed to derive `chain_id` and construct `asset_id`.
4. **Derived tables** – Anything that references `chain_id` or builds `asset_id` inherits whatever is in the seed (stablecoin dashboards, bridge supply aggregations, Databricks shares, etc.).

If the seed is stale, every consumer above continues to process the new chain but emits `null` IDs, which typically triggers `not_null`/`unique` tests only after the job has already run in prod.

---

### 3. When adding a new chain: checklist
1. **Before enabling ingestion** (or at least before the first prod dbt run):
   - Confirm the official `chain_agnostic_id` (usually `eip155:<chain_id>` for EVM, or namespace-prefixed IDs for non-EVM chains).
   - Add a new row to `seeds/chain_agnostic_ids.csv` (`chain_agnostic_id,chain`). Keep naming consistent with other seeds (`lower_snake_case` chain names).
   - Run `dbt seed --select chain_agnostic_ids --profiles-dir ~/.dbt --target <env>` locally to verify the seed loads without warnings.
2. **Open a PR** with the seed change and link any feature work enabling the chain. Ship the seed ahead of, or together with, the ingestion PR so automated runs never see the new chain without metadata.
3. **After deploy**:
   - Re-run `dbt seed` in the target environment (CI/CD or Dagster step) to push the new row upstream.
   - Trigger targeted builds for affected models/tests:  
     `dbt build --select agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18_silver agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver`
   - Spot-check `dim_chain_id_mapping` and any dashboards that read `chain_id`/`asset_id`.

---

### 4. Where else to update / verify
While the seed itself is the only place you **must** add the new chain, keep these touchpoints in mind:

| Area | Why it matters |
| --- | --- |
| `macros/standard_8d737a18_*` | All four macros (`transfers`, `traces`, `stablecoin_transfers`, `stablecoin_balances`) join the seed. Missing rows propagate null IDs everywhere. |
| `models/staging/standard_8d737a18/*.sql` | Fact and agg models call the macros or join the seed directly; they rely on populated `chain_agnostic_id`. |
| `agg_daily_stablecoin_breakdown_with_labels_silver` | Currently uses a hard-coded `chain_list`. Until that loop is refactored to read from metadata, remember to append the new chain there too. |
| `dim_chain_id_mapping` | Surfaces chain metadata to analysts; verify the new chain appears with the expected IDs. |
| Documentation (`agents/UNIFICATION_LAYER_*`) | Update the reference lists so migration status docs stay accurate. |

---

### 5. Risks when adding or changing columns
- **Renaming existing columns** (`chain`, `chain_agnostic_id`) will break every consumer that does `select chain as chain_name` or `select chain_agnostic_id`. Keep these names stable.
- **Adding columns** is safe for dbt (the seed loader handles extra fields), but remember:
  - If you plan to use new columns, update `dim_chain_id_mapping.sql` (and any other downstream selects) to project them.
  - Adding columns with uppercase or spaced headers requires quoting; prefer lowercase snake_case to avoid quoting churn.
  - Because seeds are versioned CSVs, added columns must exist for every row; otherwise the loader will mis-align values.
- **Whitespace / trailing commas** – The header currently ends with `chain_agnostic_id,chain,`. Be deliberate when editing to avoid accidental blank column names.

---

### 6. Suggestions for future hardening
- Replace the hard-coded `chain_list` in `agg_daily_stablecoin_breakdown_with_labels_silver` with a helper macro that reads from `chain_agnostic_ids` (optionally filtered by a `stablecoin_enabled` flag). This prevents a repeat of the Monad outage.
- Consider expanding the seed with metadata columns (`display_name`, `warehouse`, `is_supported_in_standard_job`) so orchestration (Dagster) and dbt can share one source of truth for enablement decisions.
- Add a lightweight CI check that compares the seed to the `chain_list` (until the refactor lands) to catch divergences before they hit prod.

---

### 7. TL;DR
1. Treat `seeds/chain_agnostic_ids.csv` as **pre-flight** for any new chain.
2. Update + seed it before the chain’s data is allowed into prod jobs.
3. Verify downstream consumers (standard macros, dim tables, agg models) and keep documentation in sync.
4. Be cautious when changing column structure—renames break everything, and new columns require coordinated updates.

Keeping this seed current is the simplest way to avoid `null chain_id` / `asset_id` cascades across the open-source Snowflake jobs.

