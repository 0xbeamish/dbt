# Phase 4: Extract Provider-Specific Topic Parsing and Gas Conversion Macros

**PR Title:** `refactor: extract provider-specific topic parsing and gas conversion macros`
**Risk:** Low | **Effort:** Medium | **Files Modified:** ~29 (3 new macro files + 26 bronze models updated)

**Items Addressed:**
- **TD-10**: Goldsky topic parsing (`SPLIT`/`split_part`/`substring` for `topics`, `topic_0`-`topic_3`, and `topic_data`) is duplicated across 16 bronze event models. The pattern is 15+ lines of identical, complex inline SQL.

**Also addressed (discovered during scan):**
- Flipside `topic_data` computation duplicated across 7 event models
- Dune `topic_data` computation duplicated across 3 event models
- Flipside gas price Gwei-to-Wei conversion (`* 1e9`) duplicated across 6 transaction models (Arbitrum excluded due to special field naming)

---

## Current State

### Goldsky Topic Parsing (16 files)

Every Goldsky bronze event model contains this identical 15-line block that converts a comma-separated `topics` string into structured columns:

```sql
-- Lines 1-5: topics array + individual topic extraction
SPLIT(re.topics, ',')::variant as topics,
nullif(split_part(re.topics, ',', 1), '')::varchar(16777216) as topic_0,
nullif(split_part(re.topics, ',', 2), '')::varchar(16777216) as topic_1,
nullif(split_part(re.topics, ',', 3), '')::varchar(16777216) as topic_2,
nullif(split_part(re.topics, ',', 4), '')::varchar(16777216) as topic_3,

-- Lines 6-10: topic_data concatenation (remove 0x prefix from topics 1-3)
nullif(concat(
    coalesce(substring(nullif(split_part(re.topics, ',', 2), ''), 3), ''),
    coalesce(substring(nullif(split_part(re.topics, ',', 3), ''), 3), ''),
    coalesce(substring(nullif(split_part(re.topics, ',', 4), ''), 3), '')
), '') as topic_data,
```

**Files affected (16):**
| Chain | File |
|-------|------|
| Abstract | `bronze_abstract_events.sql` |
| Berachain | `bronze_berachain_events.sql` |
| Celo | `bronze_celo_events.sql` |
| Codex | `bronze_codex_events.sql` |
| HyperEVM | `bronze_hyperevm_events.sql` |
| HyperEVM (backfill) | `bronze_hyperevm_backfill_events.sql` |
| HyperEVM (missing) | `bronze_hyperevm_missing_events.sql` |
| Ink | `bronze_ink_events.sql` |
| Linea | `bronze_linea_events.sql` |
| Plasma | `bronze_plasma_events.sql` |
| Plume | `bronze_plume_events.sql` |
| Soneium | `bronze_soneium_events.sql` |
| Story | `bronze_story_events.sql` |
| Tempo | `bronze_tempo_events.sql` |
| Unichain | `bronze_unichain_events.sql` |
| Worldchain | `bronze_worldchain_events.sql` |

### Flipside topic_data Computation (7 files)

Every Flipside bronze event model computes `topic_data` with this 4-line block:

```sql
nullif(concat(
    coalesce(substring(e.topic_1, 3), ''),
    coalesce(substring(e.topic_2, 3), ''),
    coalesce(substring(e.topic_3, 3), '')
), '') as topic_data,
```

**Files affected (7):** Ethereum, Polygon, Arbitrum, BSC, Avalanche, Gnosis, Optimism

### Dune topic_data Computation (3 files)

Every Dune bronze event model computes `topic_data` identically to Flipside but with `_HEX` suffix columns:

```sql
nullif(concat(
    coalesce(substring(re.TOPIC1_HEX, 3), ''),
    coalesce(substring(re.TOPIC2_HEX, 3), ''),
    coalesce(substring(re.TOPIC3_HEX, 3), '')
), '') as topic_data,
```

**Files affected (3):** Kaia, Sei, Monad

### Flipside Gas Gwei-to-Wei Conversion (6 files)

Every Flipside bronze transaction model (except Arbitrum) multiplies gas price fields by `1e9` to convert from Gwei to Wei. The pattern spans 4-6 lines depending on whether blob fields exist:

```sql
gas_price * 1e9 as gas_price,
effective_gas_price * 1e9 as effective_gas_price,
...
max_fee_per_gas * 1e9 as max_fee_per_gas,
max_priority_fee_per_gas * 1e9 as max_priority_fee_per_gas,
```

Ethereum and BSC also convert blob gas fields:
```sql
max_fee_per_blob_gas * 1e9,
blob_gas_price * 1e9,
```

**Files affected (6):** Ethereum, Polygon, BSC, Avalanche, Gnosis, Optimism

**Excluded:** Arbitrum uses `gas_price_bid * 1e9` and `gas_price_paid * 1e9` (non-standard column names, only 1 file -- not worth macro overhead).

---

## Implementation

### Step 1: Create Goldsky Topic Parsing Macro

**File:** `macros/providers/goldsky_parse_topics.sql`

```sql
{% macro goldsky_parse_topics(alias='re', topics_column='topics') %}
{#-
    Parse Goldsky's comma-separated topics string into structured columns.

    Goldsky provides event topics as a single comma-separated VARCHAR column.
    This macro expands it into:
    - topics: VARIANT array (for downstream consumers that expect array format)
    - topic_0 through topic_3: Individual VARCHAR columns (NULL if not present)
    - topic_data: Concatenated hex payload (topics 1-3 with 0x prefix removed)

    The topic_data concatenation uses a nested nullif(split_part()) pattern to
    correctly handle missing topics without producing spurious empty strings.

    Args:
        alias: Table alias for the source (default 're')
        topics_column: Column name containing comma-separated topics (default 'topics')

    Usage:
        SELECT
            re.block_number,
            {{ goldsky_parse_topics('re', 'topics') }}
            re.data
        FROM raw_events re

    Produces 6 columns: topics, topic_0, topic_1, topic_2, topic_3, topic_data
-#}
    SPLIT({{ alias }}.{{ topics_column }}, ',')::variant as topics,
    nullif(split_part({{ alias }}.{{ topics_column }}, ',', 1), '')::varchar(16777216) as topic_0,
    nullif(split_part({{ alias }}.{{ topics_column }}, ',', 2), '')::varchar(16777216) as topic_1,
    nullif(split_part({{ alias }}.{{ topics_column }}, ',', 3), '')::varchar(16777216) as topic_2,
    nullif(split_part({{ alias }}.{{ topics_column }}, ',', 4), '')::varchar(16777216) as topic_3,
    nullif(concat(
        coalesce(substring(nullif(split_part({{ alias }}.{{ topics_column }}, ',', 2), ''), 3), ''),
        coalesce(substring(nullif(split_part({{ alias }}.{{ topics_column }}, ',', 3), ''), 3), ''),
        coalesce(substring(nullif(split_part({{ alias }}.{{ topics_column }}, ',', 4), ''), 3), '')
    ), '') as topic_data
{% endmacro %}
```

### Step 2: Create Flipside/Dune topic_data Macro

**File:** `macros/providers/compute_topic_data.sql`

```sql
{% macro flipside_compute_topic_data(alias='e') %}
{#-
    Compute topic_data for Flipside bronze event models.

    Concatenates topic_1, topic_2, topic_3 with 0x prefix removed.
    Flipside provides topics as individual pre-parsed columns (topic_1, topic_2, topic_3).

    Args:
        alias: Table alias (default 'e')

    Returns:
        Single column expression: topic_data (VARCHAR, NULL if all topics are NULL)
-#}
    nullif(concat(
        coalesce(substring({{ alias }}.topic_1, 3), ''),
        coalesce(substring({{ alias }}.topic_2, 3), ''),
        coalesce(substring({{ alias }}.topic_3, 3), '')
    ), '') as topic_data
{% endmacro %}


{% macro dune_compute_topic_data(alias='re') %}
{#-
    Compute topic_data for Dune bronze event models.

    Same logic as Flipside but with Dune's _HEX column naming convention.

    Args:
        alias: Table alias (default 're')

    Returns:
        Single column expression: topic_data (VARCHAR, NULL if all topics are NULL)
-#}
    nullif(concat(
        coalesce(substring({{ alias }}.TOPIC1_HEX, 3), ''),
        coalesce(substring({{ alias }}.TOPIC2_HEX, 3), ''),
        coalesce(substring({{ alias }}.TOPIC3_HEX, 3), '')
    ), '') as topic_data
{% endmacro %}
```

### Step 3: Create Flipside Gas Conversion Macro

**File:** `macros/providers/flipside_gas_gwei_to_wei.sql`

```sql
{% macro flipside_gas_gwei_to_wei(alias='', fields=['gas_price', 'effective_gas_price', 'max_fee_per_gas', 'max_priority_fee_per_gas']) %}
{#-
    Convert Flipside gas price fields from Gwei to Wei.

    Flipside provides gas prices in Gwei (1e9 Wei). All other providers (Goldsky, Dune)
    provide gas prices in Wei. This macro standardizes Flipside to Wei for cross-provider
    consistency.

    Conversion factor: 1 Gwei = 1e9 Wei

    Default fields (present in all Flipside transaction models):
    - gas_price
    - effective_gas_price
    - max_fee_per_gas
    - max_priority_fee_per_gas

    Additional fields for chains with EIP-4844 (pass explicitly):
    - max_fee_per_blob_gas
    - blob_gas_price

    Args:
        alias: Table alias prefix. If non-empty, prepended with dot (e.g., 'rt' -> 'rt.field').
               If empty string, no prefix (bare column name).
        fields: List of gas field names to convert (default: 4 standard EIP-1559 fields)

    Usage:
        -- Standard 4-field conversion (Polygon, Avalanche, Gnosis, Optimism)
        {{ flipside_gas_gwei_to_wei() }}

        -- With blob fields (Ethereum, BSC)
        {{ flipside_gas_gwei_to_wei(fields=[
            'gas_price', 'effective_gas_price',
            'max_fee_per_gas', 'max_priority_fee_per_gas',
            'max_fee_per_blob_gas', 'blob_gas_price'
        ]) }}

    Note: Arbitrum uses gas_price_bid/gas_price_paid instead of gas_price/effective_gas_price.
    Do NOT use this macro for Arbitrum -- handle its conversions inline.
-#}
    {%- set prefix = alias ~ '.' if alias else '' -%}
    {%- for field in fields %}
    {{ prefix }}{{ field }} * 1e9 as {{ field }}{% if not loop.last %},{% endif %}
    {%- endfor %}
{% endmacro %}
```

### Step 4: Replace Inline Patterns in All Affected Models

#### Goldsky Event Models (16 files)

**Before (each file, ~15 lines):**
```sql
    SPLIT(re.topics, ',')::variant as topics,
    nullif(split_part(re.topics, ',', 1), '')::varchar(16777216) as topic_0,
    nullif(split_part(re.topics, ',', 2), '')::varchar(16777216) as topic_1,
    nullif(split_part(re.topics, ',', 3), '')::varchar(16777216) as topic_2,
    nullif(split_part(re.topics, ',', 4), '')::varchar(16777216) as topic_3,
    re.data::varchar(16777216) as data,
    ...
    nullif(concat(
        coalesce(substring(nullif(split_part(re.topics, ',', 2), ''), 3), ''),
        coalesce(substring(nullif(split_part(re.topics, ',', 3), ''), 3), ''),
        coalesce(substring(nullif(split_part(re.topics, ',', 4), ''), 3), '')
    ), '') as topic_data,
```

**After (each file, ~3 lines):**
```sql
    {{ goldsky_parse_topics('re', 'topics') }},
    re.data::varchar(16777216) as data,
```

**Note on column ordering:** The macro produces `topics, topic_0, topic_1, topic_2, topic_3, topic_data` in sequence. In the current models, `data` appears between `topic_3` and `topic_data`. The refactored version moves `topic_data` to immediately after `topic_3` (before `data`). This is a **column order change only** -- since all downstream models reference columns by name (not position), this is safe. However, verify that no `SELECT *` queries in tests or ad-hoc notebooks depend on column position.

**Alternative:** Split the macro into two calls (`goldsky_parse_topics_columns` for the 5 topic columns, `goldsky_compute_topic_data` for topic_data) to preserve exact column ordering. This adds complexity for minimal benefit -- **recommendation: accept the reorder** since column names are unchanged.

#### Flipside Event Models (7 files)

**Before:**
```sql
    nullif(concat(
        coalesce(substring(e.topic_1, 3), ''),
        coalesce(substring(e.topic_2, 3), ''),
        coalesce(substring(e.topic_3, 3), '')
    ), '') as topic_data,
```

**After:**
```sql
    {{ flipside_compute_topic_data('e') }},
```

#### Dune Event Models (3 files)

**Before:**
```sql
    nullif(concat(
        coalesce(substring(re.TOPIC1_HEX, 3), ''),
        coalesce(substring(re.TOPIC2_HEX, 3), ''),
        coalesce(substring(re.TOPIC3_HEX, 3), '')
    ), '') as topic_data,
```

**After:**
```sql
    {{ dune_compute_topic_data('re') }},
```

#### Flipside Transaction Models (6 files)

**Before (Polygon/Avalanche/Gnosis/Optimism -- 4 standard gas fields):**
```sql
    gas_price * 1e9 as gas_price,
    effective_gas_price * 1e9 as effective_gas_price,
    gas_used,
    gas_limit,
    cumulative_gas_used,
    max_fee_per_gas * 1e9 as max_fee_per_gas,
    max_priority_fee_per_gas * 1e9 as max_priority_fee_per_gas,
```

**After:**
```sql
    {{ flipside_gas_gwei_to_wei() }},
    gas_used,
    gas_limit,
    cumulative_gas_used,
```

**Note on interleaving:** The current code interleaves converted and non-converted gas fields. The macro outputs all converted fields together. This changes column ordering (gas_used/gas_limit/cumulative_gas_used move after the converted fields instead of between them). Same safety consideration as topic ordering -- all downstream references are by name.

**Alternative for minimal diff:** Use the macro with a subset and keep `gas_used`, `gas_limit`, `cumulative_gas_used` outside:

```sql
    -- Gas fields (Flipside Gwei -> Wei conversion)
    {{ flipside_gas_gwei_to_wei() }},
    gas_used,
    gas_limit,
    cumulative_gas_used,
```

This preserves the logical grouping while still eliminating the `* 1e9` duplication.

**Before (Ethereum/BSC -- with blob gas fields):**
```sql
    gas_price * 1e9 as gas_price,
    effective_gas_price * 1e9 as effective_gas_price,
    ...
    max_fee_per_gas * 1e9 as max_fee_per_gas,
    max_priority_fee_per_gas * 1e9 as max_priority_fee_per_gas,
```

Plus in `additional_chain_metadata`:
```sql
    'max_fee_per_blob_gas', max_fee_per_blob_gas * 1e9,
    'blob_gas_price', blob_gas_price * 1e9
```

**After (core gas fields only -- blob fields stay inline):**
```sql
    {{ flipside_gas_gwei_to_wei() }},
    gas_used,
    gas_limit,
    cumulative_gas_used,
```

The blob gas fields inside `object_construct_keep_null(...)` stay inline because:
1. They are inside a VARIANT constructor, not standalone columns
2. They appear in the `additional_chain_metadata` block, not the core column list
3. Wrapping them in a macro would obscure the VARIANT structure

---

## Special Cases

### Celo Epoch Reward Events

`bronze_celo_epoch_reward_events.sql` uses `re.topics[0]`, `re.topics[1]`, etc. (VARIANT array subscript, NOT comma-separated string). This model does **not** use the Goldsky topic parsing pattern and is **excluded** from this Phase.

Its `topic_data` computation is:
```sql
nullif(concat(
    coalesce(substring(re.topics[1]::varchar, 3), ''),
    coalesce(substring(re.topics[2]::varchar, 3), ''),
    coalesce(substring(re.topics[3]::varchar, 3), '')
), '') as topic_data,
```

This is close to the Flipside pattern but references VARIANT array indices. It is a one-off for epoch rewards and not worth a dedicated macro (1 file).

### Celo Goldsky Events (`address` Field)

`bronze_celo_events.sql` uses `re.address` instead of `re.contract_address` for the Goldsky raw field. The `goldsky_parse_topics` macro does not reference the contract_address field, so this difference does **not** affect topic parsing. No special handling needed.

### Arbitrum Transaction Gas Fields

Arbitrum uses `gas_price_bid` and `gas_price_paid` instead of `gas_price` and `effective_gas_price`. The `flipside_gas_gwei_to_wei` macro should NOT be used for Arbitrum. The Arbitrum model keeps its inline `* 1e9` conversions:

```sql
gas_price_bid * 1e9 as gas_price,
gas_price_paid * 1e9 as effective_gas_price,
```

This is the only Flipside chain with non-standard gas field names, so creating a parameter for it is unnecessary.

### Dune Event Models (ARRAY_CONSTRUCT pattern)

Dune models construct the `topics` array using `ARRAY_COMPACT(ARRAY_CONSTRUCT(...))`, which is a completely different pattern from Goldsky's `SPLIT` approach. The Dune `topics` array construction is only 4 lines and appears in 3 files. **This is explicitly excluded** from macro extraction -- the overhead of a macro for 3 files with a simple pattern is not justified.

Only the `topic_data` computation is extracted (via `dune_compute_topic_data`).

---

## Dependencies

- **Phase 3 must be complete** -- Phase 3 (row hash macros) and Phase 4 both modify the same bronze event models. Row hashes reference `split_part(re.topics, ...)` in Goldsky models -- Phase 3's hash macro already encapsulates those references. Applying both simultaneously would cause merge conflicts.
- **Phase 4 blocks Phase 5** -- Phase 5 (RAW layer materialization changes) touches the same chain directories.

---

## File Inventory

### New Files (3)

| File | Purpose |
|------|---------|
| `macros/providers/goldsky_parse_topics.sql` | Goldsky comma-separated topics -> structured columns |
| `macros/providers/compute_topic_data.sql` | Flipside + Dune topic_data computation (2 macros in 1 file) |
| `macros/providers/flipside_gas_gwei_to_wei.sql` | Flipside Gwei-to-Wei gas price conversion |

**Directory note:** The `macros/providers/` directory does not currently exist. It will be created alongside the existing `macros/goldsky/` and `macros/dune/` directories. This follows the emerging convention of grouping provider-specific macros by provider. Consider moving the existing `macros/goldsky/goldsky_hex_to_number.sql` and `macros/dune/transactions/get_tx_success_status.sql` into `macros/providers/` in a follow-up cleanup (not in this PR to minimize diff size).

### Modified Files (26)

| Pattern | Provider | File Count |
|---------|----------|------------|
| Topic parsing (full) | Goldsky | 16 |
| topic_data only | Flipside | 7 |
| topic_data only | Dune | 3 |
| **Subtotal events** | | **26** |
| Gas Gwei-to-Wei | Flipside | 6 |
| **Total unique files** | | **26** (6 gas files overlap with 6 Flipside event files -- but events and transactions are separate files, so **no overlap** in practice) |

Corrected breakdown:
- 26 event models (topic changes)
- 6 transaction models (gas changes)
- **32 model files total**, but since some chains have both events AND transactions modified, the unique file count is **26 event files + 6 transaction files = 32 files**.

Wait -- the events and transactions are separate SQL files, so there is truly no overlap.

**Final count: 3 new macro files + 26 event models + 6 transaction models = 35 files total.**

---

## Verification

### Compile-Time Verification

```bash
cd ~/dbt/nextgen_dbt && source syncenv

# Goldsky event models (topic parsing)
dbt compile -s bronze_ink_events bronze_celo_events bronze_plasma_events bronze_abstract_events bronze_berachain_events

# Flipside event models (topic_data)
dbt compile -s bronze_ethereum_events bronze_polygon_events bronze_arbitrum_events bronze_bsc_events

# Dune event models (topic_data)
dbt compile -s bronze_kaia_events bronze_sei_events bronze_monad_events

# Flipside gas conversion
dbt compile -s bronze_ethereum_transactions bronze_polygon_transactions bronze_avalanche_transactions bronze_gnosis_transactions

# Excluded: Verify Arbitrum unchanged
dbt compile -s bronze_arbitrum_transactions
```

### Diff Verification

Same strategy as Phase 3:

```bash
# Before refactoring
dbt compile -s tag:bronze --target dev 2>/dev/null
cp -r target/compiled/nextgen_dbt/models/chains /tmp/pre_phase4_compiled

# After refactoring
dbt compile -s tag:bronze --target dev 2>/dev/null
diff -rq target/compiled/nextgen_dbt/models/chains /tmp/pre_phase4_compiled
```

**Expected differences:** Column ordering may differ in Goldsky event models if `topic_data` moves before `data`. If this is acceptable, confirm the diff shows ONLY position changes, not content changes. If strict column-order parity is required, split the Goldsky macro into two calls (see Alternative above).

### Specific Checks

1. **Goldsky topic parsing:** Verify `topic_0` through `topic_3` produce `nullif(split_part(...), '')` with `::varchar(16777216)` cast in compiled output
2. **Flipside topic_data:** Verify `substring(e.topic_1, 3)` pattern preserved exactly
3. **Dune topic_data:** Verify uppercase `TOPIC1_HEX` column names preserved
4. **Gas conversion:** Verify `* 1e9` multiplier and `as gas_price` alias preserved
5. **Excluded models:** Verify `bronze_celo_epoch_reward_events.sql`, `bronze_arbitrum_transactions.sql`, and all Dune `ARRAY_CONSTRUCT` blocks are unchanged

---

## What NOT To Do

1. **Don't try to unify Goldsky and Flipside topic handling into one macro** -- they are fundamentally different patterns. Goldsky starts from a comma-separated string and must SPLIT + extract. Flipside starts from pre-parsed individual columns and only needs to compute topic_data. Forcing them into a single parameterized macro would be harder to read than the separate macros.

2. **Don't modify the Dune topic array pattern** (`ARRAY_COMPACT(ARRAY_CONSTRUCT(...))`) -- only 3 files use it, it is a simple 4-line pattern, and it is semantically distinct from both Goldsky and Flipside. The macro overhead is not justified.

3. **Don't change the gas conversion factor (1e9)** -- this is the correct Gwei-to-Wei multiplier and is well-documented. Do not "simplify" to `1000000000` or `pow(10, 9)`.

4. **Don't apply the gas macro to Arbitrum** -- Arbitrum's `gas_price_bid` and `gas_price_paid` fields have different semantics (bid vs paid) and non-standard naming. The single file does not justify adding parameters.

5. **Don't move the blob gas `* 1e9` conversions inside `additional_chain_metadata`** into the macro -- they are inside a `object_construct_keep_null()` call and extracting them would break the VARIANT structure or require the macro to emit partial VARIANT syntax.

6. **Don't reorder columns within models** beyond what the macro naturally produces -- if column ordering parity is important for downstream consumers, split the Goldsky macro into `goldsky_parse_topics_columns()` (topics + topic_0-3) and `goldsky_compute_topic_data()` (topic_data) to preserve the existing interleaving of `data` between `topic_3` and `topic_data`.

7. **Don't consolidate `flipside_compute_topic_data` and `dune_compute_topic_data` into a generic macro** -- the column names differ (`topic_1` vs `TOPIC1_HEX`) and a parameter to switch naming adds more complexity than two simple 5-line macros.

---

## Rollback Plan

1. **Revert the PR** -- all macros produce identical compiled output to inline patterns. Reverting restores previous behavior with zero data impact.
2. **No full refresh needed** -- topic columns and gas prices are computed at query time, not stored separately from the model output.
3. **No downstream impact** -- gold and silver models reference `topic_0`, `topic_data`, `gas_price` by name, not by computation method.

---

## Estimated Line-of-Code Impact

| Metric | Before | After | Delta |
|--------|--------|-------|-------|
| Goldsky topic parsing (16 files x ~15 lines) | ~240 | ~32 | **-208** |
| Flipside topic_data (7 files x 4 lines) | ~28 | ~7 | **-21** |
| Dune topic_data (3 files x 4 lines) | ~12 | ~3 | **-9** |
| Flipside gas conversion (6 files x ~6 lines) | ~36 | ~12 | **-24** |
| New macro files | 0 | ~95 | +95 |
| **Net change** | ~316 | ~149 | **-167 lines** |

The Goldsky topic parsing extraction provides the largest single-pattern win, eliminating ~208 lines of fragile `split_part`/`substring` logic that has historically been a source of copy-paste errors when onboarding new chains.
