---
name: reset-metadata-recency-chains
description: "Use when resetting per-chain watermarks in CORE.REGISTRY.METADATA_RECENCY back to the epoch sentinel ('1970-01-01') ahead of a per-chain rebuild, or when recovering from a botched manual UPDATE that left last_synced_at = NULL. Calls the canonical `reset_metadata_recency` macro."
---

# Reset Metadata Recency Chains

Operational skill for resetting watermarks in `CORE.REGISTRY.METADATA_RECENCY` to the canonical epoch sentinel. Use this whenever a per-chain rebuild needs the post-hook's "always advance new/epoch chains" branch to fire on the next consumer run, or when recovering from a deviation that wrote `NULL` to `last_synced_at`.

**Persona:** Data engineer running an operational reset against the registry. Methodical; one chain × consumer pair at a time; backup-first, verify-after.

## Schema invariant — read first

`last_synced_at` IS NEVER NULL. Three legal write paths:

| Origin | Mechanism | Value |
|---|---|---|
| Insert (initial row) | `int_metadata_recency` model | `'1970-01-01'::TIMESTAMP_NTZ` (epoch sentinel) |
| Post-hook advance | `update_metadata_recency` macro | `CURRENT_TIMESTAMP()` |
| Operator reset | `reset_metadata_recency` macro (this skill) | `'1970-01-01'::TIMESTAMP_NTZ` (or operator-supplied target) |

`NULL` on `last_synced_at` is INVALID. It violates the registry_job `not_null` test AND silently breaks the post-hook's epoch-branch detection (which keys on `synced_through_ts = '1970-01-01'::TIMESTAMP_NTZ`, not on NULL). The schema invariant block in `nextgen_dbt/models/registries/int_metadata_recency.sql` is the canonical statement; this skill operationalizes it.

**Catalyst.** Path C2 Step 3 (today, 2026-05-13) reset 196 rows via a handcrafted UPDATE that wrote NULL to `last_synced_at`. The registry_job not_null test correctly caught it. Samir's corrective UPDATE restored the sentinel. PR #4523 codified the invariant in the model header. This skill + the `reset_metadata_recency` macro close the loop by removing the temptation to handcraft the UPDATE next time.

## When to invoke this skill

- A new chain has been added to `evm_chains_config()` / `metrics_enabled_chains()` and you want its consumer rows in `metadata_recency` to start from epoch so the post-hook's epoch branch fires on the next run.
- A per-chain rebuild is about to fire (e.g., Path C2-style operational reset) and the affected chains' watermarks need to be parked back at the sentinel.
- A prior manual UPDATE landed `NULL` on `last_synced_at` and the registry_job `not_null` test is failing — recover by replaying through this canonical path.
- Cube backfill for a specific consumer needs a clean watermark restart for one or more chains.

Do NOT use this skill to advance watermarks forward — that's the post-hook's job, called automatically by the consuming model. This skill is reset-only.

## Procedure

### 1. Inspect current state

Query for the pairs you intend to reset. Use the canonical FQN.

```sql
SELECT
    dimension_name,
    consumer_model,
    chain,
    synced_through_ts,
    last_synced_at,
    CASE
        WHEN last_synced_at IS NULL                                THEN 'INVARIANT_VIOLATION_NULL'
        WHEN synced_through_ts = '1970-01-01'::TIMESTAMP_NTZ       THEN 'AT_EPOCH_SENTINEL'
        ELSE 'ADVANCED'
    END AS state
FROM CORE.REGISTRY.METADATA_RECENCY
WHERE dimension_name = '<your-dim>'
  AND consumer_model = '<your-consumer>'
  AND chain IN ('<chain1>', '<chain2>', ...)
ORDER BY chain;
```

Make sure you understand which rows are in scope, and whether any rows show the invariant violation (NULL).

### 2. Back up the rows in scope

Permanent backup table; not auto-cleaned. Naming convention includes the timestamp so concurrent backups don't collide. Keep until the rebuild has landed cleanly and you've confirmed the new watermarks.

```sql
CREATE TABLE CORE.REGISTRY._BACKUP_METADATA_RECENCY_<YYYYMMDD>_<HHMM>_<SCENARIO> AS
SELECT *
FROM CORE.REGISTRY.METADATA_RECENCY
WHERE dimension_name = '<your-dim>'
  AND consumer_model = '<your-consumer>'
  AND chain IN ('<chain1>', '<chain2>', ...);
```

The `<SCENARIO>` suffix is a free-form short label (e.g., `_C2_STEP3`, `_INK_ROLLOUT`) so the table is self-documenting in `SHOW TABLES IN SCHEMA CORE.REGISTRY`.

### 3. Run the canonical reset macro

The macro lives at `nextgen_dbt/macros/registries/reset_metadata_recency.sql`. It writes `'1970-01-01'::TIMESTAMP_NTZ` to BOTH `synced_through_ts` and `last_synced_at` in one atomic UPDATE, logs pre- and post-state, and warns if any `last_synced_at IS NULL` rows remain after the reset.

```bash
cd ~/farm-artemis-data/peter/projects/dbt/nextgen_dbt

DBT_PROFILES_DIR=.. dbt run-operation reset_metadata_recency \
  --args '{
    "dimension_name": "<your-dim>",
    "consumer_model": "<your-consumer>",
    "chains": ["<chain1>", "<chain2>"]
  }' \
  --target prod
```

**Args:**

- `dimension_name` (required) — dimension discriminator. Typical values: `events_metadata`, `stablecoin_contracts`.
- `consumer_model` (required) — downstream model identifier. Typical values: `decoded_events`, `token_transfers`, `token_transfer_metrics`, `token_address_metrics`, `token_supply`, etc.
- `chains` (optional list, default `[]`) — when non-empty, restricts the reset to the named chains. When EMPTY, the macro resets every row matching `(dimension_name, consumer_model)` — use with care.
- `target_value` (optional string, default `'1970-01-01'`) — the timestamp to write to both columns. Operators can override (e.g., to park a watermark at a specific dim ratification time), but `NULL` is rejected at parse time — the macro raises a compiler error if `target_value` is null/empty.

**What the macro logs:**

```
reset_metadata_recency: dimension_name='events_metadata' consumer_model='decoded_events' chains=['base', 'tempo'] target_value='1970-01-01'
  pre-state: rows_in_scope=2  already_at_target=0  null_last_synced_at=0
  post-state: rows_in_scope=2  coherent_at_target=2  null_last_synced_at=0
```

`coherent_at_target` should equal `rows_in_scope` after the UPDATE; `null_last_synced_at` should be 0. The macro emits a `WARNING` log line if either invariant is broken — investigate before proceeding.

### 4. Verify post-reset state

Re-run the inspection query from Step 1. All targeted rows should show:

- `synced_through_ts = '1970-01-01'::TIMESTAMP_NTZ`
- `last_synced_at = '1970-01-01'::TIMESTAMP_NTZ`
- `state = 'AT_EPOCH_SENTINEL'`

If any row shows `'INVARIANT_VIOLATION_NULL'`, do NOT proceed to the per-chain rebuild. Investigate first — the macro's not-null guard should make this impossible, but verify before moving on.

### 5. Run the per-chain rebuild

Once watermarks are at epoch for the targeted chains, fire the consuming model with `only_run_chains` scoped to the same set. The post-hook's "always advance new/epoch chains" branch will advance both columns on success — `synced_through_ts` to the dim's current `MAX(effective_start_ts)` (or cadence-clamped target), `last_synced_at` to `CURRENT_TIMESTAMP()`.

```bash
DBT_PROFILES_DIR=.. dbt run --select <consumer_model> --target prod \
  --vars '{"only_run_chains": ["<chain1>", "<chain2>"]}'
```

Then re-run the inspection query — every targeted row should now show `state = 'ADVANCED'`.

### 6. Retain the backup until ratified

Keep the `_BACKUP_METADATA_RECENCY_<…>` table until the rebuild has landed AND downstream consumers have run successfully (typically the next daily cadence tick). Drop it once you're confident:

```sql
DROP TABLE CORE.REGISTRY._BACKUP_METADATA_RECENCY_<YYYYMMDD>_<HHMM>_<SCENARIO>;
```

## Anti-patterns — do not do these

- **Handcrafted UPDATE with `last_synced_at = NULL`.** Violates the invariant, breaks epoch-branch detection, trips the registry_job not_null test. If you find yourself drafting an UPDATE that touches the registry, stop and use this skill.
- **Touching only `synced_through_ts` without `last_synced_at` (or vice versa).** The two columns are coherent by contract; resetting one without the other leaves a half-state that misleads the next post-hook run. The macro always writes both.
- **Reset without backup.** Always Step 2 before Step 3.
- **Reset without chain scope when scope is known.** Passing `chains=[]` matches every row for the (dim, consumer) pair. Use only when you genuinely want a full-consumer rewind.

## Cross-reference

- Canonical macro: `nextgen_dbt/macros/registries/reset_metadata_recency.sql`
- Schema invariant block: `nextgen_dbt/models/registries/int_metadata_recency.sql` (header)
- Post-hook sibling: `nextgen_dbt/macros/snowflake/hooks/update_metadata_recency.sql` (advances watermarks on consumer run; line 104 epoch-branch condition)
- Registry table: `CORE.REGISTRY.METADATA_RECENCY`
- Catalyst incident + invariant ratification: PR #4523 (`docs(metadata-recency): codify schema invariant + document reset pattern`)
