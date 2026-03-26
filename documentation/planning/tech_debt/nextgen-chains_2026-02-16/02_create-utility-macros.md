# PR 02: Create Utility Macros -- 📋 PENDING

**Risk Level:** LOW (additive only — no existing files modified)
**Estimated Effort:** Medium (3-4 hours)
**Files Modified:** 0
**Files Created:** 5 new macros
**Dependencies:** None
**Blocks:** PR 03 (Gold Events), PR 04 (Gold Transactions), PR 05 (Gold Blocks), PR 06 (Gold Traces)
**Status:** 📋 PENDING -- None of the 5 proposed macros (`get_chain_assignment`, `compute_topic_data`, `get_builder_defaults`, `gwei_to_wei`, `extract_l1_fee`) exist in `nextgen_dbt/macros/`.

---

## Context

Multiple patterns are copy-pasted across 20-87 files in the Gold and Bronze layers. Before templatizing the Gold models (PRs 03-06), we need reusable macros for the shared building blocks. This PR creates 5 utility macros that will be consumed by subsequent PRs.

---

## Files Created

All macros go in `nextgen_dbt/macros/utils/`:

1. `get_chain_assignment.sql` — Replaces 87 identical CTEs
2. `compute_topic_data.sql` — Replaces 29 identical expressions
3. `get_builder_defaults.sql` — Replaces 19 sets of hardcoded strings
4. `gwei_to_wei.sql` — Replaces 7 inline `* 1e9` conversions
5. `extract_l1_fee.sql` — Replaces 22 identical JSON path expressions

---

## Step-by-Step Implementation

### Macro 1: `get_chain_assignment.sql`

**Purpose:** Replace the `chain_assignment` CTE that appears in every Bronze model (87 files).

**Create file:** `nextgen_dbt/macros/utils/get_chain_assignment.sql`

```sql
{#
    get_chain_assignment(chain_name)

    Returns a CTE that looks up chain metadata from gold_chains_metadata.
    Used in Bronze models to assign artemis_chain_id, chain, and vm_type.

    Args:
        chain_name (string): Chain name to filter on (e.g., 'arbitrum', 'ethereum')

    Usage:
        chain_assignment as (
            {{ get_chain_assignment('arbitrum') }}
        )

    Returns columns: artemis_chain_id, chain, vm_type
#}

{% macro get_chain_assignment(chain_name) %}
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = '{{ chain_name }}'
        and is_current = true
{% endmacro %}
```

**Current pattern being replaced (87 files):**
```sql
chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'arbitrum'  -- varies per file
        and is_current = true
)
```

**New usage:**
```sql
chain_assignment as (
    {{ get_chain_assignment('arbitrum') }}
)
```

---

### Macro 2: `compute_topic_data.sql`

**Purpose:** Replace the topic_data concatenation logic in 29 event Bronze models.

**Create file:** `nextgen_dbt/macros/utils/compute_topic_data.sql`

```sql
{#
    compute_topic_data(topic_1, topic_2, topic_3)

    Computes the concatenated topic_data column from individual topics.
    Strips the '0x' prefix (first 2 chars) from each topic and concatenates.
    Returns NULL if all topics are NULL (via NULLIF on empty string).

    Args:
        topic_1 (string): Column reference for topic_1 (e.g., 'e.topic_1')
        topic_2 (string): Column reference for topic_2 (e.g., 'e.topic_2')
        topic_3 (string): Column reference for topic_3 (e.g., 'e.topic_3')

    Usage:
        {{ compute_topic_data('e.topic_1', 'e.topic_2', 'e.topic_3') }} as topic_data
#}

{% macro compute_topic_data(topic_1='topic_1', topic_2='topic_2', topic_3='topic_3') %}
    nullif(concat(
        coalesce(substring({{ topic_1 }}, 3), ''),
        coalesce(substring({{ topic_2 }}, 3), ''),
        coalesce(substring({{ topic_3 }}, 3), '')
    ), '')
{% endmacro %}
```

**Current pattern being replaced (29 files):**
```sql
    nullif(concat(
        coalesce(substring(e.topic_1, 3), ''),
        coalesce(substring(e.topic_2, 3), ''),
        coalesce(substring(e.topic_3, 3), '')
    ), '') as topic_data,
```

**New usage:**
```sql
    {{ compute_topic_data('e.topic_1', 'e.topic_2', 'e.topic_3') }} as topic_data,
```

---

### Macro 3: `get_builder_defaults.sql`

**Purpose:** Replace 4 hardcoded magic strings in 19 block Gold models.

**Create file:** `nextgen_dbt/macros/utils/get_builder_defaults.sql`

```sql
{#
    get_builder_defaults()

    Returns the 4 default builder columns for chains without builder enrichment.
    Only Ethereum has real builder data (from ethereum_builder_tags lookup in Bronze).
    All other chains use these defaults.

    Usage:
        {{ get_builder_defaults() }}

    Returns 4 columns: builder_name, builder_censors, builder_entity, builder_category
#}

{% macro get_builder_defaults() %}
    'Unknown' as builder_name,
    'Non-Censoring' as builder_censors,
    'Unknown' as builder_entity,
    'Block Proposer' as builder_category
{% endmacro %}
```

**Current pattern being replaced (19 files):**
```sql
    'Unknown' as builder_name,
    'Non-Censoring' as builder_censors,
    'Unknown' as builder_entity,
    'Block Proposer' as builder_category,
```

**New usage:**
```sql
    {{ get_builder_defaults() }},
```

---

### Macro 4: `gwei_to_wei.sql`

**Purpose:** Replace inline `* 1e9` conversions in 7 Flipside Bronze transaction models.

**Create file:** `nextgen_dbt/macros/utils/gwei_to_wei.sql`

```sql
{#
    gwei_to_wei(column_name)

    Converts a Gwei-denominated value to Wei by multiplying by 1e9.
    Flipside provides gas-related fields in Gwei; our schema standardizes to Wei.

    Args:
        column_name (string): Column reference containing Gwei value

    Usage:
        {{ gwei_to_wei('gas_price_bid') }} as gas_price
#}

{% macro gwei_to_wei(column_name) %}
    {{ column_name }} * 1e9
{% endmacro %}
```

**Current pattern being replaced (7 files):**
```sql
    gas_price_bid * 1e9 as gas_price,
    max_fee_per_gas * 1e9 as max_fee_per_gas,
```

**New usage:**
```sql
    {{ gwei_to_wei('gas_price_bid') }} as gas_price,
    {{ gwei_to_wei('max_fee_per_gas') }} as max_fee_per_gas,
```

---

### Macro 5: `extract_l1_fee.sql`

**Purpose:** Replace identical JSON path extraction in 22 Gold transaction models.

**Create file:** `nextgen_dbt/macros/utils/extract_l1_fee.sql`

```sql
{#
    extract_l1_fee(metadata_col)

    Extracts the L1 fee from the additional_chain_metadata VARIANT column.
    Returns NULL for L1 chains (no l1_settlement_data) and L2 chains without L1 fee data.

    Args:
        metadata_col (string): Column reference for additional_chain_metadata
            (default: 'additional_chain_metadata')

    Usage:
        {{ extract_l1_fee() }} as l1_fee
#}

{% macro extract_l1_fee(metadata_col='additional_chain_metadata') %}
    {{ metadata_col }}:l1_settlement_data:l1_fee::float
{% endmacro %}
```

**Current pattern being replaced (22 files):**
```sql
    additional_chain_metadata:l1_settlement_data:l1_fee::float as l1_fee,
```

**New usage:**
```sql
    {{ extract_l1_fee() }} as l1_fee,
```

---

## Verification Checklist

1. **Verify macros compile:**
   ```bash
   cd ~/dbt/nextgen_dbt && source syncenv
   dbt compile -s gold_arbitrum_events
   ```
   Even though no models use the new macros yet, this confirms the macro files parse without syntax errors.

2. **Test each macro in isolation:** Create a temporary test model or use `dbt run-operation`:
   ```bash
   dbt run-operation get_chain_assignment --args '{"chain_name": "arbitrum"}'
   ```
   Verify it generates the expected SQL.

3. **Verify no naming conflicts:** Search for existing macros with the same names:
   ```bash
   grep -r "macro get_chain_assignment\|macro compute_topic_data\|macro get_builder_defaults\|macro gwei_to_wei\|macro extract_l1_fee" nextgen_dbt/macros/
   ```
   Expected: No results (no conflicts).

4. **Verify directory exists:**
   ```bash
   ls nextgen_dbt/macros/utils/
   ```
   If `utils/` doesn't exist, create it first.

---

## What NOT To Do

1. **Do NOT modify any existing model files in this PR.** This PR is purely additive (new macro files only). The macros will be consumed in PRs 03-07.

2. **Do NOT add Jinja `{% call %}` blocks or complex control flow.** These macros should be simple text substitutions. Keep them readable for junior engineers.

3. **Do NOT use `adapter.dispatch()` or cross-database patterns.** This codebase is Snowflake-only.

4. **Do NOT create a single monolithic macro file.** Each macro gets its own file for discoverability and git blame clarity.

5. **Do NOT add the macros to `dbt_project.yml` dispatch config.** dbt auto-discovers macros in the `macros/` directory. No config changes needed.
