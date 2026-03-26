# PR 07: Extract Row Hash Computation Macro -- 📋 PENDING

**Risk Level:** HIGH (touches 88 Bronze files, changes hash computation logic)
**Estimated Effort:** Large (6-8 hours)
**Files Modified:** ~88 Bronze model files
**Files Created:** 1 macro
**Dependencies:** None (independent of Gold template PRs)
**Blocks:** None
**Status:** 📋 PENDING -- No `build_source_row_hash` macro exists in `nextgen_dbt/macros/`.

---

## Context

Every Bronze model computes a `source_row_hash` via an MD5 hash of key columns. The pattern is structurally identical across all 88 files but the **field list varies by asset type and provider**. This is the most complex extraction because:

1. Different asset types hash different columns (events hash topics+data, transactions hash addresses+gas fields, etc.)
2. Different providers have different field names for the same concept
3. Some chains have extra fields in the hash (e.g., Arbitrum's `timeboosted`, `l1_block_number`)

The macro must be flexible enough to handle all variations via a field configuration list.

---

## Important Design Decision

**This PR uses a field-list approach, NOT a one-size-fits-all approach.** Each Bronze model passes its specific list of hash fields to the macro. The macro handles the `md5(concat_ws('|', ...))` wrapping and the `coalesce(..., '')` pattern for each field.

---

## Files Created

**`nextgen_dbt/macros/utils/build_source_row_hash.sql`**

```sql
{#
    build_source_row_hash(fields)

    Generates an MD5 hash from a list of field specifications.
    Each field can be a simple column name or a dict with transformation options.

    Args:
        fields (list): List of field specs. Each element is either:
            - A string: column name (coalesced to '' as varchar)
            - A dict with keys:
                - 'col': column name (required)
                - 'transform': 'lower' | 'numeric' | 'varchar' | 'none' (default: 'varchar')
                - 'precision': int (for 'numeric' transform, passed to normalize_numeric_for_hash)

    Usage:
        {{ build_source_row_hash([
            {'col': 'contract_address', 'transform': 'lower'},
            {'col': 'tx_from_address', 'transform': 'lower'},
            'topic_0',
            'topic_1',
            'topic_2',
            'topic_3',
            'data'
        ]) }} as source_row_hash

    Generates:
        md5(concat_ws('|',
            coalesce(lower(contract_address), ''),
            coalesce(lower(tx_from_address), ''),
            coalesce(topic_0, ''),
            ...
        ))
#}

{% macro build_source_row_hash(fields) %}
    md5(concat_ws('|',
    {%- for field in fields %}
        {%- if field is mapping %}
            {%- if field.transform == 'lower' %}
        coalesce(lower({{ field.col }}), '')
            {%- elif field.transform == 'numeric' %}
        {{ normalize_numeric_for_hash(field.col, precision=field.get('precision', 18)) }}
            {%- elif field.transform == 'none' %}
        {{ field.col }}
            {%- else %}
        coalesce({{ field.col }}::varchar, '')
            {%- endif %}
        {%- else %}
        coalesce({{ field }}, '')
        {%- endif %}
        {%- if not loop.last %},{% endif %}
    {%- endfor %}
    ))
{% endmacro %}
```

---

## Example Migration: Bronze Events (Flipside)

**Current pattern (`bronze_arbitrum_events.sql` lines 78-87):**
```sql
    md5(concat_ws('|',
        coalesce(lower(e.contract_address), ''),
        coalesce(lower(e.origin_from_address), ''),
        coalesce(lower(e.origin_to_address), ''),
        coalesce(e.topic_0, ''),
        coalesce(e.topic_1, ''),
        coalesce(e.topic_2, ''),
        coalesce(e.topic_3, ''),
        coalesce(e.data, '')
    )) as source_row_hash
```

**After:**
```sql
    {{ build_source_row_hash([
        {'col': 'e.contract_address', 'transform': 'lower'},
        {'col': 'e.origin_from_address', 'transform': 'lower'},
        {'col': 'e.origin_to_address', 'transform': 'lower'},
        'e.topic_0',
        'e.topic_1',
        'e.topic_2',
        'e.topic_3',
        'e.data'
    ]) }} as source_row_hash
```

---

## Migration Strategy

Because each asset type and provider has different hash fields, this PR should be done in **4 sub-batches** (one per asset type):

### Sub-batch 1: Bronze Events (all providers)
- ~22 files, simplest hash (7-8 fields, mostly topic/data columns)

### Sub-batch 2: Bronze Blocks (all providers)
- ~20 files, medium complexity (mix of numeric and varchar fields)

### Sub-batch 3: Bronze Transactions (all providers)
- ~22 files, most complex (15-20 fields including `normalize_numeric_for_hash` calls)
- **Extra care needed:** Transaction hashes include chain-specific fields (Arbitrum: `timeboosted`, `l1_block_number`; Ethereum: `y_parity`, `r`, `s`, `v`)

### Sub-batch 4: Bronze Traces (all providers)
- ~17 files, medium complexity

---

## Verification Checklist

**CRITICAL: Hash stability is paramount.** If the hash computation changes even slightly, incremental models will see every row as "changed" and do a full re-merge.

1. **For EVERY migrated file, diff the compiled SQL:**
   ```bash
   # Before migration
   dbt compile -s bronze_arbitrum_events && cp target/compiled/.../bronze_arbitrum_events.sql /tmp/before.sql
   # After migration
   dbt compile -s bronze_arbitrum_events && diff /tmp/before.sql target/compiled/.../bronze_arbitrum_events.sql
   ```
   The `md5(concat_ws(...))` expression must be **character-for-character identical** in the compiled output.

2. **Test hash stability on dev:** Run a model incrementally and verify 0 rows are updated when no source data changed:
   ```bash
   dbt run -s bronze_arbitrum_events
   # Run again immediately:
   dbt run -s bronze_arbitrum_events
   # Second run should process 0 rows (no changes)
   ```

3. **Spot-check all 4 asset types** (one chain per asset type minimum).

---

## What NOT To Do

1. **Do NOT change the field order in any hash.** MD5 is order-dependent. `md5('a|b')` != `md5('b|a')`. The field order must be preserved exactly.

2. **Do NOT add or remove fields from any hash.** This changes the hash value for every row, causing a full re-process.

3. **Do NOT change `coalesce(..., '')` to `coalesce(..., 'NULL')` or any other sentinel.** The existing pattern uses empty string. Changing this breaks hash stability.

4. **Do NOT try to unify hash fields across providers.** Flipside events hash `origin_from_address`, Goldsky events hash `tx_from_address` (different column names from different RAW sources). Each file's hash field list was carefully chosen.

5. **Do NOT migrate Silver models in this PR.** Silver models have their own hash patterns (they append enrichment fields to the Bronze hash). Keep this PR focused on Bronze only.

6. **Do NOT rush this PR.** It is the highest-risk PR in the sequence. Take time to verify hash stability for every file.
