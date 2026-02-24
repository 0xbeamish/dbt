# Phase 1: Config Fixes and Hardcoded References

**PR Title:** `fix: add missing chain configs, sources, and replace hardcoded refs`
**Risk:** Low | **Effort:** Small | **Files Modified:** ~8
**Tech Debt IDs:** TD-01, TD-02, TD-03, TD-15

## Dependencies

- **Depends on:** Nothing (first phase)
- **Blocks:** Phase 2, 3, 4, 5 (they modify the same model files that this PR touches or enables)

---

## Items Addressed

### TD-01: Add plume and worldchain to `dbt_project.yml`

**Problem:** Both chains have complete model folders with RAW, bronze, silver, and gold layers, but no entry in `dbt_project.yml` under the `evm_chains` section. Without a config entry, `dbt run` and `dbt ls` cannot discover these models. They are invisible to the scheduler.

- Plume: `models/chains/evm/plume/goldsky/` (3 raw, 3 bronze, 3 silver, 3 gold = 12 models)
- Worldchain: `models/chains/evm/worldchain/goldsky/` (4 raw, 4 bronze, 4 silver, 4 gold = 16 models)

**Fix:** Add config entries for both chains matching the pattern of existing Goldsky chains. Use the same structure as `ink`, `plasma`, or `tempo`:

```yaml
# Plume via Goldsky
plume:
  goldsky:
    raw:
      +database: RAW
      +schema: PLUME
      +materialized: view
    bronze:
      +database: BRONZE
      +schema: PLUME
      +materialized: incremental
    silver:
      +database: SILVER
      +schema: PLUME
      +materialized: incremental
    gold:
      +database: GOLD
      +schema: PLUME
      +materialized: incremental
# Worldchain via Goldsky
worldchain:
  goldsky:
    raw:
      +database: RAW
      +schema: WORLDCHAIN
      +materialized: view
    bronze:
      +database: BRONZE
      +schema: WORLDCHAIN
      +materialized: incremental
    silver:
      +database: SILVER
      +schema: WORLDCHAIN
      +materialized: incremental
    gold:
      +database: GOLD
      +schema: WORLDCHAIN
      +materialized: incremental
```

**Placement:** Insert alphabetically in the `evm:` section of `dbt_project.yml`, after `optimism:` for `plume:` and after `unichain:` for `worldchain:`. Follow the existing comment convention (e.g., `# Plume via Goldsky`).

**Note:** Both chains already have source YAML files (`plume_sources.yml` and `worldchain_sources.yml`) and fully built model SQL. This config entry is the only missing piece.

**File modified:**
1. `nextgen_dbt/dbt_project.yml`

---

### TD-02: Create missing source YAML files

**Problem:** Upon investigation, both `kaia_sources.yml` and `worldchain_sources.yml` already exist:
- `models/chains/evm/kaia/dune/raw/kaia_sources.yml` -- present and correct
- `models/chains/evm/worldchain/goldsky/raw/worldchain_sources.yml` -- present and correct

**Resolution:** This item is already resolved. No action needed. Mark TD-02 as complete.

---

### TD-03: Replace 3 hardcoded `PC_DBT_DB.PROD.*` references

There are exactly 3 files in the `models/` directory that contain hardcoded `PC_DBT_DB.PROD` references (confirmed via grep). A fourth occurrence in `legacy_sources.yml` is intentional and should not be changed.

#### TD-03a: `fact_evm_decoded_events.sql` -- hardcoded dim_events_silver join

**File:** `models/core/evm/fact_evm_decoded_events.sql` (line 174)

**Current code:**
```sql
inner join PC_DBT_DB.PROD.dim_events_silver ed
    on e.topic_0 = ed.topic_zero
    and e.indexed_topic_count = ed.indexed_topic_count
```

**Problem:** This bypasses dbt's dependency graph. If `dim_events_silver` is rebuilt or moved, this model would silently read stale data. The `LEGACY_PROD` source already exists in `legacy_sources.yml` (database: `PC_DBT_DB`, schema: `PROD`) but does not include `dim_events_silver` in its table list.

**Fix (two steps):**

1. Add `dim_events_silver` to `models/legacy_sources.yml`:
```yaml
      - name: dim_events_silver
        description: "Legacy event signature dimension table (topic_zero to event_name mapping)"
```

2. Replace the hardcoded reference in `fact_evm_decoded_events.sql`:
```sql
inner join {{ source('LEGACY_PROD', 'dim_events_silver') }} ed
    on e.topic_0 = ed.topic_zero
    and e.indexed_topic_count = ed.indexed_topic_count
```

**Files modified:**
1. `nextgen_dbt/models/legacy_sources.yml`
2. `nextgen_dbt/models/core/evm/fact_evm_decoded_events.sql`

#### TD-03b: `raw_celo_epoch_reward_events.sql` -- hardcoded HEX_TO_INT UDF

**File:** `models/chains/evm/celo/goldsky/raw/raw_celo_epoch_reward_events.sql` (line 41)

**Current code:**
```sql
PC_DBT_DB.PROD.HEX_TO_INT(value:"logIndex"::string)::number(38,0) as log_index,
```

**Problem:** References a legacy UDF by fully qualified name. The nextgen project already has a `goldsky_hex_to_number()` macro (`macros/goldsky/goldsky_hex_to_number.sql`) that handles the same hex-to-number conversion with proper null/empty handling. This macro is already used in 60+ other Goldsky models.

**Fix:** Replace the UDF call with the existing macro:
```sql
{{ goldsky_hex_to_number("value:\"logIndex\"::string") }}::number(38,0) as log_index,
```

**Alternative (simpler):** Since `logIndex` is a simple decimal-or-hex field, and epoch reward events have well-formed log indices, native Snowflake SQL also works:
```sql
try_to_number(
    nullif(ltrim(nullif(replace(upper(trim(value:"logIndex"::string)), '0X', ''), ''), '0'), ''),
    repeat('X', greatest(length(nullif(ltrim(nullif(replace(upper(trim(value:"logIndex"::string)), '0X', ''), ''), '0'), '')), 1))
)::number(38,0) as log_index,
```

**Recommended approach:** Use `goldsky_hex_to_number()` for consistency with the rest of the codebase. It already handles all edge cases (null, empty string, hex with `0x` prefix, plain decimal).

**File modified:**
1. `nextgen_dbt/models/chains/evm/celo/goldsky/raw/raw_celo_epoch_reward_events.sql`

#### TD-03c: `fact_equities_narratives.sql` -- dead commented CLAUDE_COMPLETE block

**File:** `models/equities/narratives/all/fact_equities_narratives.sql` (lines 145-191)

**Current code (lines 145-191):**
```sql
    /*
    -- Uncomment this block to enable LLM summary generation:
    PC_DBT_DB.PROD.CLAUDE_COMPLETE(
        '
## Context
You are extracting investment-relevant signals from financial documents...
...
' || LEFT(COALESCE(text_chunk, ''), 8000)
    ) as summary_blob,
    */
```

**Problem:** This is a 47-line commented-out block containing a hardcoded reference to a production UDF. The block is preceded by a detailed explanation comment (lines 120-140) and followed by `NULL as summary_blob,` which is the active code. The commented block is dead code that inflates the file and triggers false positives in hardcoded-reference scans.

**Fix:** Remove only the dead commented-out SQL block (lines 145-191). Preserve:
- The explanation comment block (lines 120-140) -- it documents the feature intent and cost estimates
- The active `NULL as summary_blob,` placeholder (line 143)
- The `chunk_sequence,` line that follows (line 193)

**After removal, the relevant section should read:**
```sql
    ===================================================================================
    */

    -- Placeholder when LLM generation is disabled
    NULL as summary_blob,

    chunk_sequence,
```

**File modified:**
1. `nextgen_dbt/models/equities/narratives/all/fact_equities_narratives.sql`

---

### TD-15: Fix nested YAML config for equities price_data

**File:** `nextgen_dbt/dbt_project.yml` (lines 562-570)

**Current state:**
```yaml
      price_data:
        massive:
          +database: GOLD
          +schema: EQUITIES
          +materialized: table
          gold:
            +database: GOLD
            +schema: EQUITIES
            +materialized: table
```

**Problem:** The `gold:` key is nested under `massive:`, making it a child of `massive:`. This correctly maps to the directory path `price_data/massive/gold/`, but the `massive:` level applies `+database: GOLD`, `+schema: EQUITIES`, `+materialized: table` to everything under `massive/` -- including the `gold/` subfolder. The `gold:` override is therefore redundant (same values) but structurally misleading. More importantly, there is a `silver/` subfolder at `price_data/massive/silver/` with the file `silver_equities_price_historical_data.sql` that has no config entry. It inherits `+database: GOLD` from the `massive:` parent, but silver models should use `+database: SILVER`.

**Fix:** Add the missing `silver:` config and keep `gold:` as a sibling. Both remain nested under `massive:` to match the directory structure:

```yaml
      price_data:
        massive:
          silver:
            +database: SILVER
            +schema: EQUITIES
            +materialized: incremental
          gold:
            +database: GOLD
            +schema: EQUITIES
            +materialized: table
```

This removes the catch-all config from `massive:` (which incorrectly applied GOLD database to silver models) and gives each subfolder its own explicit config.

**File modified:**
1. `nextgen_dbt/dbt_project.yml` (same file as TD-01)

---

## Complete File List

| # | File | Change |
|---|------|--------|
| 1 | `nextgen_dbt/dbt_project.yml` | Add plume + worldchain config entries (TD-01); fix price_data nesting (TD-15) |
| 2 | `nextgen_dbt/models/legacy_sources.yml` | Add `dim_events_silver` to LEGACY_PROD source (TD-03a) |
| 3 | `nextgen_dbt/models/core/evm/fact_evm_decoded_events.sql` | Replace hardcoded `PC_DBT_DB.PROD.dim_events_silver` with `{{ source() }}` (TD-03a) |
| 4 | `nextgen_dbt/models/chains/evm/celo/goldsky/raw/raw_celo_epoch_reward_events.sql` | Replace `PC_DBT_DB.PROD.HEX_TO_INT()` with `goldsky_hex_to_number()` macro (TD-03b) |
| 5 | `nextgen_dbt/models/equities/narratives/all/fact_equities_narratives.sql` | Remove dead commented CLAUDE_COMPLETE block (TD-03c) |

**Total: 5 files modified, 0 files created**

---

## Step-by-Step Implementation

1. **Add plume and worldchain config entries to `dbt_project.yml`.** Insert after the appropriate alphabetical positions in the `evm:` section. Use the exact YAML shown above.

2. **Fix the price_data nesting in `dbt_project.yml`.** Replace lines 562-570 with the corrected structure shown above.

3. **Add `dim_events_silver` to `legacy_sources.yml`.** Add the table entry under the `LEGACY_PROD` source.

4. **Replace the hardcoded ref in `fact_evm_decoded_events.sql`.** Change `PC_DBT_DB.PROD.dim_events_silver` to `{{ source('LEGACY_PROD', 'dim_events_silver') }}`.

5. **Replace the UDF call in `raw_celo_epoch_reward_events.sql`.** Change `PC_DBT_DB.PROD.HEX_TO_INT(value:"logIndex"::string)` to `{{ goldsky_hex_to_number("value:\"logIndex\"::string") }}`.

6. **Remove the dead commented block in `fact_equities_narratives.sql`.** Delete lines 145-191 (the `/* ... */` block containing `CLAUDE_COMPLETE`). Keep the explanation comment above it and the `NULL as summary_blob,` line.

7. **Compile and verify:**
   ```bash
   cd ~/dbt/nextgen_dbt && source syncenv
   dbt ls -s models/chains/evm/plume/
   dbt ls -s models/chains/evm/worldchain/
   dbt compile -s fact_evm_decoded_events
   dbt compile -s raw_celo_epoch_reward_events
   dbt compile -s fact_equities_narratives
   dbt parse
   ```

---

## Verification Checklist

- [ ] `dbt ls -s models/chains/evm/plume/` returns all 12 plume models (3 raw + 3 bronze + 3 silver + 3 gold)
- [ ] `dbt ls -s models/chains/evm/worldchain/` returns all 16 worldchain models (4 raw + 4 bronze + 4 silver + 4 gold)
- [ ] `dbt compile -s fact_evm_decoded_events` succeeds; compiled SQL contains `source('LEGACY_PROD', 'dim_events_silver')` resolved to `PC_DBT_DB.PROD.dim_events_silver`
- [ ] `dbt compile -s raw_celo_epoch_reward_events` succeeds; compiled SQL contains the `goldsky_hex_to_number` expansion (no `PC_DBT_DB.PROD.HEX_TO_INT`)
- [ ] `dbt compile -s fact_equities_narratives` succeeds; compiled SQL does not contain `CLAUDE_COMPLETE`
- [ ] `dbt parse` succeeds with no warnings about unresolved references
- [ ] `grep -rn "PC_DBT_DB.PROD" nextgen_dbt/models/ --include="*.sql"` returns 0 results (only `legacy_sources.yml` should reference `PC_DBT_DB` and it is a `.yml` file)
- [ ] `dbt compile -s silver_equities_price_historical_data` succeeds and targets `SILVER.EQUITIES` schema (not `GOLD.EQUITIES`)

---

## What NOT To Do

- **Don't add `enabled: false` for plume or worldchain.** They have complete model pipelines and should be production-ready.
- **Don't create a full `dim_events_silver` model in nextgen.** Use `{{ source('LEGACY_PROD', 'dim_events_silver') }}` as a bridge. Building a nextgen replacement is a separate initiative.
- **Don't modify the CLAUDE_COMPLETE UDF itself.** Just remove the dead commented-out code block that references it. The UDF lives in legacy and is not part of this project.
- **Don't change the `NULL as summary_blob,` active line.** Only remove the commented alternative.
- **Don't touch the explanation comment block (lines 120-140).** It documents how to re-enable LLM summaries in the future and includes cost estimates.
- **Don't change `legacy_sources.yml` beyond adding the one new table entry.** The existing entries are correct and used by validation tests.
- **Don't modify any bronze model SQL in this PR.** Those changes belong to Phase 2 (chain assignment macro).

---

## Rollback Plan

1. **Revert the PR.** All changes are additive config or reference swaps.
2. **No data impact.** Config entries in `dbt_project.yml` only affect model discovery. Source references compile to the same SQL. Removing dead commented code has no runtime effect.
3. **No `--full-refresh` needed.** None of these changes alter materialization logic or schema.
