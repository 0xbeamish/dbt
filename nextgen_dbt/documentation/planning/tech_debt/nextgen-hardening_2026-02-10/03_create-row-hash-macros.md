# Phase 3: Create Row Hash Macros

**PR Title:** `refactor: extract source_row_hash into reusable macros per fact type`
**Risk Level:** Medium
**Estimated Effort:** 3-4 hours
**Files Modified:** ~25 (4 new macros + ~21 bronze models)

## Items Addressed
- TD-06: Row hashing duplicated 20+ times

## Dependencies
- **Depends on:** Phase 2 (modifies same bronze files)
- **Blocks:** Phase 4 (modifies same Optimism files)

---

## Analysis: Hash Field Comparison

### Blocks Hash Fields

**Flipside (non-Ethereum)** -- Used by: Avalanche, BSC, Optimism

| Field | Expression |
|-------|-----------|
| tx_count | `coalesce(rb.tx_count::varchar, '')` |
| gas_used | `coalesce(rb.gas_used::varchar, '')` |
| gas_limit | `coalesce(rb.gas_limit::varchar, '')` |
| size | `coalesce(rb.size::varchar, '')` |
| miner | `coalesce(lower(rb.miner), '')` |
| base_fee_per_gas | `coalesce(rb.base_fee_per_gas::varchar, '')` |
| blob_gas_used | `coalesce(rb.blob_gas_used::varchar, '')` |
| excess_blob_gas | `coalesce(rb.excess_blob_gas::varchar, '')` |

**Flipside (Ethereum only)** -- Adds 4 builder enrichment fields from LEFT JOIN

| Field | Expression |
|-------|-----------|
| tx_count | `coalesce(rb.tx_count::varchar, '')` |
| gas_used | `coalesce(rb.gas_used::varchar, '')` |
| gas_limit | `coalesce(rb.gas_limit::varchar, '')` |
| size | `coalesce(rb.size::varchar, '')` |
| miner | `coalesce(lower(rb.miner), '')` |
| base_fee_per_gas | `coalesce(rb.base_fee_per_gas::varchar, '')` |
| blob_gas_used | `coalesce(rb.blob_gas_used::varchar, '')` |
| excess_blob_gas | `coalesce(rb.excess_blob_gas::varchar, '')` |
| builder_name | `coalesce(bt.builder_name, '')` |
| builder_censors | `coalesce(bt.builder_censors, '')` |
| builder_entity | `coalesce(bt.builder_entity, '')` |
| builder_category | `coalesce(bt.builder_category, '')` |

**Goldsky** -- Used by: Plasma, Abstract, HyperEVM, Worldchain, Tempo

| Field | Expression |
|-------|-----------|
| tx_count | `coalesce(cb.transaction_count::varchar, '')` |
| gas_used | `coalesce(cb.gas_used_converted::varchar, '')` |
| gas_limit | `coalesce(cb.gas_limit_converted::varchar, '')` |
| size | `coalesce(cb.size_converted::varchar, '')` |
| miner | `coalesce(lower(cb.miner), '')` |
| base_fee_per_gas | `coalesce(cb.base_fee_per_gas_converted::varchar, '')` |

**Dune (Kaia)** -- Minimal set, no blob fields

| Field | Expression |
|-------|-----------|
| gas_used | `coalesce(rb.GAS_USED::varchar, '')` |
| gas_limit | `coalesce(rb.GAS_LIMIT::varchar, '')` |
| size | `coalesce(rb.SIZE::varchar, '')` |
| miner | `coalesce(lower(rb.MINER_HEX), '')` |
| base_fee_per_gas | `coalesce(rb.BASE_FEE_PER_GAS::varchar, '')` |

**Blocks summary:**

| Field | Flipside | Goldsky | Dune |
|-------|----------|---------|------|
| tx_count | Y | Y | N |
| gas_used | Y | Y | Y |
| gas_limit | Y | Y | Y |
| size | Y | Y | Y |
| miner | Y (lower) | Y (lower) | Y (lower) |
| base_fee_per_gas | Y | Y | Y |
| blob_gas_used | Y | N | N |
| excess_blob_gas | Y | N | N |
| builder_name | Ethereum only | N | N |
| builder_censors | Ethereum only | N | N |
| builder_entity | Ethereum only | N | N |
| builder_category | Ethereum only | N | N |

### Events Hash Fields

**Flipside** -- Used by: Ethereum, Avalanche, BSC, Optimism

| Field | Expression |
|-------|-----------|
| contract_address | `coalesce(lower(e.contract_address), '')` |
| tx_from_address | `coalesce(lower(e.origin_from_address), '')` |
| tx_to_address | `coalesce(lower(e.origin_to_address), '')` |
| topic_0 | `coalesce(e.topic_0, '')` |
| topic_1 | `coalesce(e.topic_1, '')` |
| topic_2 | `coalesce(e.topic_2, '')` |
| topic_3 | `coalesce(e.topic_3, '')` |
| data | `coalesce(e.data, '')` |

**Goldsky** -- Used by: Plasma, Abstract, HyperEVM (main + backfill + missing), Worldchain, Tempo

| Field | Expression |
|-------|-----------|
| contract_address | `coalesce(lower(re.contract_address), '')` |
| topic_0 | `coalesce(nullif(split_part(re.topics, ',', 1), ''), '')` |
| topic_1 | `coalesce(nullif(split_part(re.topics, ',', 2), ''), '')` |
| topic_2 | `coalesce(nullif(split_part(re.topics, ',', 3), ''), '')` |
| topic_3 | `coalesce(nullif(split_part(re.topics, ',', 4), ''), '')` |
| data | `coalesce(re.data, '')` |

**Dune (Kaia)** -- Same shape as Flipside but with Dune column names

| Field | Expression |
|-------|-----------|
| contract_address | `coalesce(lower(re.CONTRACT_ADDRESS_HEX), '')` |
| tx_from_address | `coalesce(lower(re.TX_FROM_HEX), '')` |
| tx_to_address | `coalesce(lower(re.TX_TO_HEX), '')` |
| topic_0 | `coalesce(re.TOPIC0_HEX, '')` |
| topic_1 | `coalesce(re.TOPIC1_HEX, '')` |
| topic_2 | `coalesce(re.TOPIC2_HEX, '')` |
| topic_3 | `coalesce(re.TOPIC3_HEX, '')` |
| data | `coalesce(re.DATA_HEX, '')` |

**Events summary:**

| Field | Flipside | Goldsky | Dune |
|-------|----------|---------|------|
| contract_address | Y (lower) | Y (lower) | Y (lower) |
| tx_from_address | Y (lower) | N | Y (lower) |
| tx_to_address | Y (lower) | N | Y (lower) |
| topic_0 | Y | Y (split_part) | Y |
| topic_1 | Y | Y (split_part) | Y |
| topic_2 | Y | Y (split_part) | Y |
| topic_3 | Y | Y (split_part) | Y |
| data | Y | Y | Y |

Key difference: Goldsky events do NOT include `tx_from_address` / `tx_to_address` in the hash (these fields are null in Goldsky Bronze and only enriched in Silver). Goldsky also parses topics from a comma-separated string via `split_part()` + `nullif()`.

### Transactions Hash Fields

Transactions are the most complex -- there is significant variation across sources. The "core" fields are consistent but each source adds its own tail.

**Flipside (L1)** -- Used by: Ethereum, Avalanche, BSC

| # | Field | Expression |
|---|-------|-----------|
| 1 | from_address | `coalesce(lower(from_address), '')` |
| 2 | to_address | `coalesce(lower(to_address), '')` |
| 3 | value_precise_raw | `coalesce(value_precise_raw::varchar, '')` |
| 4 | input_data | `coalesce(input_data, '')` |
| 5 | gas_used | `coalesce(gas_used::varchar, '')` |
| 6 | gas_limit | `coalesce(gas_limit::varchar, '')` |
| 7 | tx_fee | `{{ normalize_numeric_for_hash('tx_fee', precision=18) }}` |
| 8 | tx_fee_precise | `coalesce(tx_fee_precise::varchar, '')` |
| 9 | gas_price | `{{ normalize_numeric_for_hash('gas_price', precision=9) }}` |
| 10 | effective_gas_price | `{{ normalize_numeric_for_hash('effective_gas_price', precision=9) }}` |
| 11 | max_fee_per_gas | `{{ normalize_numeric_for_hash('max_fee_per_gas', precision=9) }}` |
| 12 | max_priority_fee_per_gas | `{{ normalize_numeric_for_hash('max_priority_fee_per_gas', precision=9) }}` |
| 13 | blob_gas_used | `coalesce(blob_gas_used::varchar, '')` |
| 14 | blob_gas_price | `{{ normalize_numeric_for_hash('blob_gas_price', precision=9) }}` |
| 15 | max_fee_per_blob_gas | `{{ normalize_numeric_for_hash('max_fee_per_blob_gas', precision=9) }}` |
| 16 | access_list | `coalesce(access_list::varchar, '')` |
| 17 | authorization_list | `coalesce(authorization_list::varchar, '')` |
| 18 | y_parity | `coalesce(y_parity::varchar, '')` |

**Flipside (L2 -- Optimism)** -- Drops blob + authorization_list fields, adds L1 fee fields

| # | Field | Expression |
|---|-------|-----------|
| 1 | from_address | `coalesce(lower(from_address), '')` |
| 2 | to_address | `coalesce(lower(to_address), '')` |
| 3 | value_precise_raw | `coalesce(value_precise_raw::varchar, '')` |
| 4 | input_data | `coalesce(input_data, '')` |
| 5 | gas_used | `coalesce(gas_used::varchar, '')` |
| 6 | gas_limit | `coalesce(gas_limit::varchar, '')` |
| 7 | tx_fee | `{{ normalize_numeric_for_hash('tx_fee', precision=18) }}` |
| 8 | tx_fee_precise | `coalesce(tx_fee_precise::varchar, '')` |
| 9 | gas_price | `{{ normalize_numeric_for_hash('gas_price', precision=9) }}` |
| 10 | effective_gas_price | `{{ normalize_numeric_for_hash('effective_gas_price', precision=9) }}` |
| 11 | max_fee_per_gas | `{{ normalize_numeric_for_hash('max_fee_per_gas', precision=9) }}` |
| 12 | max_priority_fee_per_gas | `{{ normalize_numeric_for_hash('max_priority_fee_per_gas', precision=9) }}` |
| 13 | access_list | `coalesce(access_list::varchar, '')` |
| 14 | y_parity | `coalesce(y_parity::varchar, '')` |
| 15 | l1_fee | `{{ normalize_numeric_for_hash('l1_fee', precision=18) }}` |
| 16 | l1_fee_precise_raw | `coalesce(l1_fee_precise_raw::varchar, '')` |
| 17 | l1_gas_used | `{{ normalize_numeric_for_hash('l1_gas_used', precision=0) }}` |
| 18 | l1_gas_price | `{{ normalize_numeric_for_hash('l1_gas_price', precision=9) }}` |

**Goldsky (L1, no L2 fields)** -- Used by: Plasma, HyperEVM, Tempo

| # | Field | Expression |
|---|-------|-----------|
| 1 | from_address | `coalesce(lower(ct.from_address), '')` |
| 2 | to_address | `coalesce(lower(ct.to_address), '')` |
| 3 | value | `coalesce(ct.value_converted::varchar, '')` |
| 4 | input | `coalesce(ct.input, '')` |
| 5 | gas_used | `coalesce(ct.gas_used_converted::varchar, '')` |
| 6 | gas_limit | `coalesce(ct.gas_limit_converted::varchar, '')` |
| 7 | tx_fee | `{{ normalize_numeric_for_hash('...gas_used * effective_gas_price / 1e18', precision=18) }}` |
| 8 | tx_fee_precise | `coalesce((...gas_used * effective_gas_price)::varchar, '')` |
| 9 | gas_price | `coalesce(ct.gas_price_converted::varchar, '')` |
| 10 | effective_gas_price | `coalesce(coalesce(ct.effective_gas_price_converted, ct.gas_price_converted)::varchar, '')` |
| 11 | max_fee_per_gas | `coalesce(ct.max_fee_per_gas_converted::varchar, '')` |
| 12 | max_priority_fee_per_gas | `coalesce(ct.max_priority_fee_per_gas_converted::varchar, '')` |
| 13 | max_fee_per_blob_gas | `coalesce(ct.max_fee_per_blob_gas_converted::varchar, '')` |
| 14 | blob_versioned_hashes | `coalesce(ct.blob_versioned_hashes::varchar, '')` |

Plasma/HyperEVM additionally append Goldsky superset fields:

| 15 | receipt_contract_address | `coalesce(lower(ct.receipt_contract_address), '')` |
| 16 | receipt_root_hash | `coalesce(ct.receipt_root_hash, '')` |
| 17 | receipt_l1_blob_base_fee_scalar | `coalesce(ct.receipt_l1_blob_base_fee_scalar, '')` |
| 18 | receipt_l1_block_number | `coalesce(ct.receipt_l1_block_number, '')` |
| 19 | receipt_l1_base_fee_scalar | `coalesce(ct.receipt_l1_base_fee_scalar, '')` |
| 20 | gateway_fee | `coalesce(ct.gateway_fee, '')` |
| 21 | fee_currency | `coalesce(lower(ct.fee_currency), '')` |
| 22 | gateway_fee_recipient | `coalesce(lower(ct.gateway_fee_recipient), '')` |

**Goldsky (L2, with L2 fields)** -- Used by: Abstract, Worldchain

Same as Goldsky L1 (fields 1-14 + superset fields 15-22), **plus** L2-specific fields inserted at positions 15-19:

| 15 | l1_fee | `coalesce(ct.l1_fee_converted::varchar, '')` |
| 16 | l1_gas_used | `coalesce(ct.l1_gas_used_converted::varchar, '')` |
| 17 | l1_gas_price | `coalesce(ct.l1_gas_price_converted::varchar, '')` |
| 18 | l1_fee_scalar | `coalesce(ct.l1_fee_scalar_converted::varchar, '')` |
| 19 | l1_blob_base_fee | `coalesce(ct.l1_blob_base_fee_converted::varchar, '')` |
| 20-27 | (superset) | same as Plasma/HyperEVM fields 15-22 |

**Dune (Kaia)** -- Uses `normalize_numeric_for_hash` with `precision=0` for Wei integers

| # | Field | Expression |
|---|-------|-----------|
| 1 | from_address | `coalesce(lower(rt.FROM_HEX), '')` |
| 2 | to_address | `coalesce(lower(rt.TO_HEX), '')` |
| 3 | value | `coalesce(rt.VALUE_BINARY::varchar, '')` |
| 4 | input | `coalesce(rt.DATA_HEX, '')` |
| 5 | gas_used | `coalesce(rt.GAS_USED::varchar, '')` |
| 6 | gas_limit | `coalesce(rt.GAS_LIMIT::varchar, '')` |
| 7 | tx_fee | `{{ normalize_numeric_for_hash('...GAS_USED * coalesce(MAX_FEE, GAS_PRICE) / 1e18', precision=18) }}` |
| 8 | tx_fee_precise | `{{ normalize_numeric_for_hash('...GAS_USED * coalesce(MAX_FEE, GAS_PRICE)', precision=0) }}` |
| 9 | gas_price | `{{ normalize_numeric_for_hash('rt.GAS_PRICE', precision=0) }}` |
| 10 | effective_gas_price | `{{ normalize_numeric_for_hash('coalesce(rt.MAX_FEE_PER_GAS, rt.GAS_PRICE)', precision=0) }}` |
| 11 | max_fee_per_gas | `{{ normalize_numeric_for_hash('rt.MAX_FEE_PER_GAS', precision=0) }}` |
| 12 | max_priority_fee_per_gas | `{{ normalize_numeric_for_hash('rt.MAX_PRIORITY_FEE_PER_GAS', precision=0) }}` |
| 13 | access_list | `coalesce(rt.ACCESS_LIST::varchar, '')` |

**Ethereum genesis transactions** -- Completely custom, minimal set

| # | Field | Expression |
|---|-------|-----------|
| 1 | from_address | `coalesce(lower(from_address), '')` |
| 2 | to_address | `coalesce(lower(to_address), '')` |
| 3 | value_raw | `coalesce(value_raw::varchar, '')` |
| 4 | gas_used | `coalesce(gas_used::varchar, '')` |
| 5 | gas_limit | `coalesce(gas_limit::varchar, '')` |
| 6 | gas_price | `coalesce(gas_price::varchar, '')` |

### Traces Hash Fields

**Flipside** -- Used by: Ethereum, Avalanche, BSC, Optimism

| Field | Expression |
|-------|-----------|
| from_address | `coalesce(lower(r.from_address), '')` |
| to_address | `coalesce(lower(r.to_address), '')` |
| value_precise_raw | `coalesce(r.value_precise_raw::varchar, '')` |
| input | `coalesce(r.input, '')` |
| output | `coalesce(r.output, '')` |
| type | `coalesce(r.type, '')` |
| gas | `coalesce(r.gas::varchar, '')` |
| gas_used | `coalesce(r.gas_used::varchar, '')` |

**Goldsky** -- Used by: Plasma, HyperEVM, Worldchain

| Field | Expression |
|-------|-----------|
| from_address | `coalesce(lower(ct.from_address), '')` |
| to_address | `coalesce(lower(ct.to_address), '')` |
| value | `coalesce(ct.value_converted::varchar, '')` |
| input | `coalesce(ct.input, '')` |
| output | `coalesce(ct.output, '')` |
| type | `coalesce(coalesce(ct.trace_type, ct.call_type, ct.reward_type), '')` |
| gas | `coalesce(ct.gas_converted::varchar, '')` |
| gas_used | `coalesce(ct.gas_used_converted::varchar, '')` |

**Dune (Kaia)**

| Field | Expression |
|-------|-----------|
| from_address | `coalesce(lower(rt.FROM_HEX), '')` |
| to_address | `coalesce(lower(rt.TO_HEX), '')` |
| value | `coalesce(rt.VALUE_BINARY::varchar, '')` |
| input | `coalesce(rt.INPUT_HEX, '')` |
| output | `coalesce(rt.OUTPUT_HEX, '')` |
| type | `coalesce(rt.TYPE, '')` |
| gas | `coalesce(rt.GAS::varchar, '')` |
| gas_used | `coalesce(rt.GAS_USED::varchar, '')` |

**Traces summary:** All three sources hash the SAME 8 logical fields in the SAME order. The only difference is column naming / pre-conversion aliases. This is the cleanest candidate for a macro.

---

## Design Decision: One Macro vs Multiple

**Recommendation: Four macros (one per fact type), not one uber-macro.**

Rationale:

1. **Traces and Events are clean wins.** All sources hash the same logical fields -- only the column references differ. A single macro per fact type with column-name parameters produces identical SQL and is easy to reason about.

2. **Blocks are nearly clean.** The core set of 6 fields is identical across all sources. Flipside adds `blob_gas_used` and `excess_blob_gas`; Ethereum adds 4 builder fields. These can be handled via optional list parameters.

3. **Transactions are too divergent for a single macro.** The field lists vary by source AND by L1/L2 architecture. Flipside L1 has 18 fields, Flipside L2 (Optimism) has 18 different fields, Goldsky L1 has 14+8 superset fields, Goldsky L2 has 14+5+8, Dune has 13, and genesis has 6. A single macro with enough parameters to handle all of these would be more complex than the inline code it replaces.

**Final plan:**

| Macro | Covers | Complexity |
|-------|--------|------------|
| `build_blocks_row_hash` | All blocks models | Low -- optional lists for extra fields |
| `build_events_row_hash` | All events models | Low -- parameterized column names |
| `build_traces_row_hash` | All traces models | Low -- parameterized column names |
| (no macro) | Transactions | N/A -- too divergent, keep inline |

The transactions hash is intentionally excluded from this phase. The variation across sources (normalize_numeric_for_hash with different precisions, computed expressions like `gas_used * effective_gas_price / 1e18`, Goldsky superset fields, L2 fields) makes a single macro fragile and hard to verify. Transactions can be addressed in a future phase once a pattern stabilizes across more chains.

---

## New Macros

### File: `macros/helpers/build_blocks_row_hash.sql`

```sql
{% macro build_blocks_row_hash(
    tx_count_col,
    gas_used_col,
    gas_limit_col,
    size_col,
    miner_col,
    base_fee_per_gas_col,
    extra_fields=[]
) %}
{#-
    Builds the source_row_hash for Bronze blocks models.

    Core fields (all sources): tx_count, gas_used, gas_limit, size, miner, base_fee_per_gas
    Optional extra_fields: list of pre-formatted coalesce expressions to append.
      - Flipside adds: blob_gas_used, excess_blob_gas
      - Ethereum adds: builder_name, builder_censors, builder_entity, builder_category

    CRITICAL: The field order and coalesce/cast pattern MUST match existing production hashes.
    Changing field order or casting will invalidate all existing hashes and trigger full rebuilds.

    Usage (Flipside non-Ethereum):
        {{ build_blocks_row_hash(
            tx_count_col='rb.tx_count',
            gas_used_col='rb.gas_used',
            gas_limit_col='rb.gas_limit',
            size_col='rb.size',
            miner_col='rb.miner',
            base_fee_per_gas_col='rb.base_fee_per_gas',
            extra_fields=[
                "coalesce(rb.blob_gas_used::varchar, '')",
                "coalesce(rb.excess_blob_gas::varchar, '')"
            ]
        ) }}

    Usage (Goldsky):
        {{ build_blocks_row_hash(
            tx_count_col='cb.transaction_count',
            gas_used_col='cb.gas_used_converted',
            gas_limit_col='cb.gas_limit_converted',
            size_col='cb.size_converted',
            miner_col='cb.miner',
            base_fee_per_gas_col='cb.base_fee_per_gas_converted'
        ) }}
-#}
md5(concat_ws('|',
    coalesce({{ tx_count_col }}::varchar, ''),
    coalesce({{ gas_used_col }}::varchar, ''),
    coalesce({{ gas_limit_col }}::varchar, ''),
    coalesce({{ size_col }}::varchar, ''),
    coalesce(lower({{ miner_col }}), ''),
    coalesce({{ base_fee_per_gas_col }}::varchar, '')
    {%- if extra_fields %},
    {{ extra_fields | join(',\n    ') }}
    {%- endif %}
))
{% endmacro %}
```

### File: `macros/helpers/build_events_row_hash.sql`

```sql
{% macro build_events_row_hash(
    contract_address_col,
    topic_0_col,
    topic_1_col,
    topic_2_col,
    topic_3_col,
    data_col,
    tx_from_address_col=none,
    tx_to_address_col=none
) %}
{#-
    Builds the source_row_hash for Bronze events models.

    Core fields (all sources): contract_address, topic_0-3, data
    Optional: tx_from_address, tx_to_address (Flipside/Dune have these; Goldsky does not)

    CRITICAL: Field order matters for hash consistency.
    - Flipside/Dune: contract_address, tx_from, tx_to, topic_0-3, data (8 fields)
    - Goldsky: contract_address, topic_0-3, data (6 fields)

    The caller is responsible for passing pre-formatted expressions for topics.
    Goldsky callers pass `nullif(split_part(...), '')` expressions.
    Flipside/Dune callers pass simple column references.

    Usage (Flipside):
        {{ build_events_row_hash(
            contract_address_col='e.contract_address',
            topic_0_col="coalesce(e.topic_0, '')",
            topic_1_col="coalesce(e.topic_1, '')",
            topic_2_col="coalesce(e.topic_2, '')",
            topic_3_col="coalesce(e.topic_3, '')",
            data_col="coalesce(e.data, '')",
            tx_from_address_col='e.origin_from_address',
            tx_to_address_col='e.origin_to_address'
        ) }}

    Usage (Goldsky):
        {{ build_events_row_hash(
            contract_address_col='re.contract_address',
            topic_0_col="coalesce(nullif(split_part(re.topics, ',', 1), ''), '')",
            topic_1_col="coalesce(nullif(split_part(re.topics, ',', 2), ''), '')",
            topic_2_col="coalesce(nullif(split_part(re.topics, ',', 3), ''), '')",
            topic_3_col="coalesce(nullif(split_part(re.topics, ',', 4), ''), '')",
            data_col="coalesce(re.data, '')"
        ) }}
-#}
md5(concat_ws('|',
    coalesce(lower({{ contract_address_col }}), ''),
    {%- if tx_from_address_col is not none %}
    coalesce(lower({{ tx_from_address_col }}), ''),
    coalesce(lower({{ tx_to_address_col }}), ''),
    {%- endif %}
    {{ topic_0_col }},
    {{ topic_1_col }},
    {{ topic_2_col }},
    {{ topic_3_col }},
    {{ data_col }}
))
{% endmacro %}
```

### File: `macros/helpers/build_traces_row_hash.sql`

```sql
{% macro build_traces_row_hash(
    from_address_col,
    to_address_col,
    value_col,
    input_col,
    output_col,
    type_col,
    gas_col,
    gas_used_col
) %}
{#-
    Builds the source_row_hash for Bronze traces models.

    All sources hash the same 8 logical fields in the same order.
    The caller passes pre-formatted column references (including any pre-conversion aliases).

    CRITICAL: Field order is from_address, to_address, value, input, output, type, gas, gas_used.
    This order MUST NOT change or existing hashes will be invalidated.

    Usage (Flipside):
        {{ build_traces_row_hash(
            from_address_col='r.from_address',
            to_address_col='r.to_address',
            value_col='r.value_precise_raw',
            input_col="coalesce(r.input, '')",
            output_col="coalesce(r.output, '')",
            type_col="coalesce(r.type, '')",
            gas_col='r.gas',
            gas_used_col='r.gas_used'
        ) }}

    Usage (Goldsky):
        {{ build_traces_row_hash(
            from_address_col='ct.from_address',
            to_address_col='ct.to_address',
            value_col='ct.value_converted',
            input_col="coalesce(ct.input, '')",
            output_col="coalesce(ct.output, '')",
            type_col="coalesce(coalesce(ct.trace_type, ct.call_type, ct.reward_type), '')",
            gas_col='ct.gas_converted',
            gas_used_col='ct.gas_used_converted'
        ) }}
-#}
md5(concat_ws('|',
    coalesce(lower({{ from_address_col }}), ''),
    coalesce(lower({{ to_address_col }}), ''),
    coalesce({{ value_col }}::varchar, ''),
    {{ input_col }},
    {{ output_col }},
    {{ type_col }},
    coalesce({{ gas_col }}::varchar, ''),
    coalesce({{ gas_used_col }}::varchar, '')
))
{% endmacro %}
```

---

## Changes Per Model Type

### Blocks -- Before (Flipside non-Ethereum, e.g. Avalanche):

```sql
        md5(concat_ws('|',
            coalesce(rb.tx_count::varchar, ''),
            coalesce(rb.gas_used::varchar, ''),
            coalesce(rb.gas_limit::varchar, ''),
            coalesce(rb.size::varchar, ''),
            coalesce(lower(rb.miner), ''),
            coalesce(rb.base_fee_per_gas::varchar, ''),
            coalesce(rb.blob_gas_used::varchar, ''),
            coalesce(rb.excess_blob_gas::varchar, '')
        )) as source_row_hash
```

### Blocks -- After (Flipside non-Ethereum):

```sql
        {{ build_blocks_row_hash(
            tx_count_col='rb.tx_count',
            gas_used_col='rb.gas_used',
            gas_limit_col='rb.gas_limit',
            size_col='rb.size',
            miner_col='rb.miner',
            base_fee_per_gas_col='rb.base_fee_per_gas',
            extra_fields=[
                "coalesce(rb.blob_gas_used::varchar, '')",
                "coalesce(rb.excess_blob_gas::varchar, '')"
            ]
        ) }} as source_row_hash
```

### Blocks -- Before (Ethereum, with builder enrichment):

```sql
        md5(concat_ws('|',
            coalesce(rb.tx_count::varchar, ''),
            coalesce(rb.gas_used::varchar, ''),
            coalesce(rb.gas_limit::varchar, ''),
            coalesce(rb.size::varchar, ''),
            coalesce(lower(rb.miner), ''),
            coalesce(rb.base_fee_per_gas::varchar, ''),
            coalesce(rb.blob_gas_used::varchar, ''),
            coalesce(rb.excess_blob_gas::varchar, ''),
            coalesce(bt.builder_name, ''),
            coalesce(bt.builder_censors, ''),
            coalesce(bt.builder_entity, ''),
            coalesce(bt.builder_category, '')
        )) as source_row_hash
```

### Blocks -- After (Ethereum):

```sql
        {{ build_blocks_row_hash(
            tx_count_col='rb.tx_count',
            gas_used_col='rb.gas_used',
            gas_limit_col='rb.gas_limit',
            size_col='rb.size',
            miner_col='rb.miner',
            base_fee_per_gas_col='rb.base_fee_per_gas',
            extra_fields=[
                "coalesce(rb.blob_gas_used::varchar, '')",
                "coalesce(rb.excess_blob_gas::varchar, '')",
                "coalesce(bt.builder_name, '')",
                "coalesce(bt.builder_censors, '')",
                "coalesce(bt.builder_entity, '')",
                "coalesce(bt.builder_category, '')"
            ]
        ) }} as source_row_hash
```

### Blocks -- Before (Goldsky, e.g. Plasma):

```sql
    md5(concat_ws('|',
        coalesce(cb.transaction_count::varchar, ''),
        coalesce(cb.gas_used_converted::varchar, ''),
        coalesce(cb.gas_limit_converted::varchar, ''),
        coalesce(cb.size_converted::varchar, ''),
        coalesce(lower(cb.miner), ''),
        coalesce(cb.base_fee_per_gas_converted::varchar, '')
    )) as source_row_hash
```

### Blocks -- After (Goldsky):

```sql
    {{ build_blocks_row_hash(
        tx_count_col='cb.transaction_count',
        gas_used_col='cb.gas_used_converted',
        gas_limit_col='cb.gas_limit_converted',
        size_col='cb.size_converted',
        miner_col='cb.miner',
        base_fee_per_gas_col='cb.base_fee_per_gas_converted'
    ) }} as source_row_hash
```

### Blocks -- Before (Dune/Kaia):

```sql
    md5(concat_ws('|',
        coalesce(rb.GAS_USED::varchar, ''),
        coalesce(rb.GAS_LIMIT::varchar, ''),
        coalesce(rb.SIZE::varchar, ''),
        coalesce(lower(rb.MINER_HEX), ''),
        coalesce(rb.BASE_FEE_PER_GAS::varchar, '')
    )) as source_row_hash
```

### Blocks -- After (Dune/Kaia):

**IMPORTANT: Dune/Kaia blocks do NOT include `tx_count` in their hash.** The macro's `tx_count_col` cannot simply be set to `none` because the macro unconditionally emits that field as the first element. Two options:

**Option A (recommended):** Keep Kaia blocks inline. It is the only Dune blocks model and has 5 fields vs the 6-field core. Adding a conditional for one model adds complexity for minimal gain.

**Option B:** Add a `tx_count_col=none` conditional to the macro. This makes the macro harder to verify and reason about, and saves only one model.

**Decision: Keep Kaia blocks inline.** Total models addressed by the blocks macro: 9 out of 10. Kaia remains inline.

---

### Events -- Before (Flipside, e.g. Ethereum):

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

### Events -- After (Flipside):

```sql
    {{ build_events_row_hash(
        contract_address_col='e.contract_address',
        topic_0_col="coalesce(e.topic_0, '')",
        topic_1_col="coalesce(e.topic_1, '')",
        topic_2_col="coalesce(e.topic_2, '')",
        topic_3_col="coalesce(e.topic_3, '')",
        data_col="coalesce(e.data, '')",
        tx_from_address_col='e.origin_from_address',
        tx_to_address_col='e.origin_to_address'
    ) }} as source_row_hash
```

### Events -- Before (Goldsky, e.g. Plasma):

```sql
    md5(concat_ws('|',
        coalesce(lower(re.contract_address), ''),
        coalesce(nullif(split_part(re.topics, ',', 1), ''), ''),
        coalesce(nullif(split_part(re.topics, ',', 2), ''), ''),
        coalesce(nullif(split_part(re.topics, ',', 3), ''), ''),
        coalesce(nullif(split_part(re.topics, ',', 4), ''), ''),
        coalesce(re.data, '')
    )) as source_row_hash
```

### Events -- After (Goldsky):

```sql
    {{ build_events_row_hash(
        contract_address_col='re.contract_address',
        topic_0_col="coalesce(nullif(split_part(re.topics, ',', 1), ''), '')",
        topic_1_col="coalesce(nullif(split_part(re.topics, ',', 2), ''), '')",
        topic_2_col="coalesce(nullif(split_part(re.topics, ',', 3), ''), '')",
        topic_3_col="coalesce(nullif(split_part(re.topics, ',', 4), ''), '')",
        data_col="coalesce(re.data, '')"
    ) }} as source_row_hash
```

### Events -- Before (Dune/Kaia):

```sql
    md5(concat_ws('|',
        coalesce(lower(re.CONTRACT_ADDRESS_HEX), ''),
        coalesce(lower(re.TX_FROM_HEX), ''),
        coalesce(lower(re.TX_TO_HEX), ''),
        coalesce(re.TOPIC0_HEX, ''),
        coalesce(re.TOPIC1_HEX, ''),
        coalesce(re.TOPIC2_HEX, ''),
        coalesce(re.TOPIC3_HEX, ''),
        coalesce(re.DATA_HEX, '')
    )) as source_row_hash
```

### Events -- After (Dune/Kaia):

```sql
    {{ build_events_row_hash(
        contract_address_col='re.CONTRACT_ADDRESS_HEX',
        topic_0_col="coalesce(re.TOPIC0_HEX, '')",
        topic_1_col="coalesce(re.TOPIC1_HEX, '')",
        topic_2_col="coalesce(re.TOPIC2_HEX, '')",
        topic_3_col="coalesce(re.TOPIC3_HEX, '')",
        data_col="coalesce(re.DATA_HEX, '')",
        tx_from_address_col='re.TX_FROM_HEX',
        tx_to_address_col='re.TX_TO_HEX'
    ) }} as source_row_hash
```

---

### Traces -- Before (Flipside, e.g. Ethereum):

```sql
        md5(concat_ws('|',
            coalesce(lower(r.from_address), ''),
            coalesce(lower(r.to_address), ''),
            coalesce(r.value_precise_raw::varchar, ''),
            coalesce(r.input, ''),
            coalesce(r.output, ''),
            coalesce(r.type, ''),
            coalesce(r.gas::varchar, ''),
            coalesce(r.gas_used::varchar, '')
        )) as source_row_hash
```

### Traces -- After (Flipside):

```sql
        {{ build_traces_row_hash(
            from_address_col='r.from_address',
            to_address_col='r.to_address',
            value_col='r.value_precise_raw',
            input_col="coalesce(r.input, '')",
            output_col="coalesce(r.output, '')",
            type_col="coalesce(r.type, '')",
            gas_col='r.gas',
            gas_used_col='r.gas_used'
        ) }} as source_row_hash
```

### Traces -- Before (Goldsky, e.g. Plasma):

```sql
        md5(concat_ws('|',
            coalesce(lower(ct.from_address), ''),
            coalesce(lower(ct.to_address), ''),
            coalesce(ct.value_converted::varchar, ''),
            coalesce(ct.input, ''),
            coalesce(ct.output, ''),
            coalesce(coalesce(ct.trace_type, ct.call_type, ct.reward_type), ''),
            coalesce(ct.gas_converted::varchar, ''),
            coalesce(ct.gas_used_converted::varchar, '')
        )) as source_row_hash
```

### Traces -- After (Goldsky):

```sql
        {{ build_traces_row_hash(
            from_address_col='ct.from_address',
            to_address_col='ct.to_address',
            value_col='ct.value_converted',
            input_col="coalesce(ct.input, '')",
            output_col="coalesce(ct.output, '')",
            type_col="coalesce(coalesce(ct.trace_type, ct.call_type, ct.reward_type), '')",
            gas_col='ct.gas_converted',
            gas_used_col='ct.gas_used_converted'
        ) }} as source_row_hash
```

### Traces -- Before (Dune/Kaia):

```sql
        md5(concat_ws('|',
            coalesce(lower(rt.FROM_HEX), ''),
            coalesce(lower(rt.TO_HEX), ''),
            coalesce(rt.VALUE_BINARY::varchar, ''),
            coalesce(rt.INPUT_HEX, ''),
            coalesce(rt.OUTPUT_HEX, ''),
            coalesce(rt.TYPE, ''),
            coalesce(rt.GAS::varchar, ''),
            coalesce(rt.GAS_USED::varchar, '')
        )) as source_row_hash
```

### Traces -- After (Dune/Kaia):

```sql
        {{ build_traces_row_hash(
            from_address_col='rt.FROM_HEX',
            to_address_col='rt.TO_HEX',
            value_col='rt.VALUE_BINARY',
            input_col="coalesce(rt.INPUT_HEX, '')",
            output_col="coalesce(rt.OUTPUT_HEX, '')",
            type_col="coalesce(rt.TYPE, '')",
            gas_col='rt.GAS',
            gas_used_col='rt.GAS_USED'
        ) }} as source_row_hash
```

---

## Complete File List

### New macro files (3)

| # | File | Description |
|---|------|-------------|
| 1 | `macros/helpers/build_blocks_row_hash.sql` | Blocks hash macro |
| 2 | `macros/helpers/build_events_row_hash.sql` | Events hash macro |
| 3 | `macros/helpers/build_traces_row_hash.sql` | Traces hash macro |

### Modified blocks models (9 of 10 -- Kaia remains inline)

| # | File | Source |
|---|------|--------|
| 1 | `models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_blocks.sql` | Flipside |
| 2 | `models/chains/evm/avalanche/flipside/bronze/bronze_avalanche_blocks.sql` | Flipside |
| 3 | `models/chains/evm/bsc/flipside/bronze/bronze_bsc_blocks.sql` | Flipside |
| 4 | `models/chains/evm/optimism/flipside/bronze/bronze_optimism_blocks.sql` | Flipside |
| 5 | `models/chains/evm/plasma/goldsky/bronze/bronze_plasma_blocks.sql` | Goldsky |
| 6 | `models/chains/evm/abstract/goldsky/bronze/bronze_abstract_blocks.sql` | Goldsky |
| 7 | `models/chains/evm/hyperevm/goldsky/bronze/bronze_hyperevm_blocks.sql` | Goldsky |
| 8 | `models/chains/evm/worldchain/goldsky/bronze/bronze_worldchain_blocks.sql` | Goldsky |
| 9 | `models/chains/evm/tempo/goldsky/bronze/bronze_tempo_blocks.sql` | Goldsky |

### Modified events models (12)

| # | File | Source |
|---|------|--------|
| 1 | `models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_events.sql` | Flipside |
| 2 | `models/chains/evm/avalanche/flipside/bronze/bronze_avalanche_events.sql` | Flipside |
| 3 | `models/chains/evm/bsc/flipside/bronze/bronze_bsc_events.sql` | Flipside |
| 4 | `models/chains/evm/optimism/flipside/bronze/bronze_optimism_events.sql` | Flipside |
| 5 | `models/chains/evm/kaia/dune/bronze/bronze_kaia_events.sql` | Dune |
| 6 | `models/chains/evm/plasma/goldsky/bronze/bronze_plasma_events.sql` | Goldsky |
| 7 | `models/chains/evm/abstract/goldsky/bronze/bronze_abstract_events.sql` | Goldsky |
| 8 | `models/chains/evm/hyperevm/goldsky/bronze/bronze_hyperevm_events.sql` | Goldsky |
| 9 | `models/chains/evm/hyperevm/goldsky/bronze/bronze_hyperevm_backfill_events.sql` | Goldsky |
| 10 | `models/chains/evm/hyperevm/goldsky/bronze/bronze_hyperevm_missing_events.sql` | Goldsky |
| 11 | `models/chains/evm/worldchain/goldsky/bronze/bronze_worldchain_events.sql` | Goldsky |
| 12 | `models/chains/evm/tempo/goldsky/bronze/bronze_tempo_events.sql` | Goldsky |

### Modified traces models (8)

| # | File | Source |
|---|------|--------|
| 1 | `models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_traces.sql` | Flipside |
| 2 | `models/chains/evm/avalanche/flipside/bronze/bronze_avalanche_traces.sql` | Flipside |
| 3 | `models/chains/evm/bsc/flipside/bronze/bronze_bsc_traces.sql` | Flipside |
| 4 | `models/chains/evm/optimism/flipside/bronze/bronze_optimism_traces.sql` | Flipside |
| 5 | `models/chains/evm/kaia/dune/bronze/bronze_kaia_traces.sql` | Dune |
| 6 | `models/chains/evm/plasma/goldsky/bronze/bronze_plasma_traces.sql` | Goldsky |
| 7 | `models/chains/evm/hyperevm/goldsky/bronze/bronze_hyperevm_traces.sql` | Goldsky |
| 8 | `models/chains/evm/worldchain/goldsky/bronze/bronze_worldchain_traces.sql` | Goldsky |

### NOT modified (remain inline)

| # | File | Reason |
|---|------|--------|
| 1 | `models/chains/evm/kaia/dune/bronze/bronze_kaia_blocks.sql` | Missing tx_count -- 5-field hash does not match macro's 6-field core |
| 2 | `models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_genesis_transactions.sql` | Custom 6-field hash unique to genesis transactions |
| 3 | All 11 transactions models | Too divergent across sources/L1/L2 -- keep inline |

**Total: 3 new files + 29 modified files = 32 files in this PR**

---

## Step-by-Step Implementation

### Step 1: Create the three macro files

Create the files listed above in `macros/helpers/`. Each macro should include the full docstring showing usage examples for each data source.

### Step 2: Replace hash expressions in blocks models

Start with one model per source type and validate before proceeding:

1. Replace `bronze_avalanche_blocks.sql` hash with `build_blocks_row_hash` (Flipside non-Ethereum)
2. Run `dbt compile -s bronze_avalanche_blocks` and diff the compiled SQL against the current version
3. Verify the `md5(concat_ws(...))` expression is **character-for-character identical**
4. If verified, apply to all other Flipside blocks: BSC, Optimism
5. Replace `bronze_ethereum_blocks.sql` (Flipside with builder_tags via `extra_fields`)
6. Compile and diff
7. Replace Goldsky blocks: Plasma, Abstract, HyperEVM, Worldchain, Tempo
8. Compile and diff one (e.g., Plasma)

### Step 3: Replace hash expressions in events models

1. Replace `bronze_ethereum_events.sql` (Flipside with tx_from/tx_to)
2. Compile and diff
3. Apply to remaining Flipside events: Avalanche, BSC, Optimism
4. Replace `bronze_kaia_events.sql` (Dune with TX_FROM_HEX/TX_TO_HEX)
5. Compile and diff
6. Replace `bronze_plasma_events.sql` (Goldsky, no tx_from/tx_to)
7. Compile and diff
8. Apply to remaining Goldsky events: Abstract, HyperEVM (main + backfill + missing), Worldchain, Tempo

### Step 4: Replace hash expressions in traces models

1. Replace `bronze_ethereum_traces.sql` (Flipside)
2. Compile and diff
3. Apply to remaining Flipside traces: Avalanche, BSC, Optimism
4. Replace `bronze_kaia_traces.sql` (Dune)
5. Compile and diff
6. Replace `bronze_plasma_traces.sql` (Goldsky)
7. Compile and diff
8. Apply to remaining Goldsky traces: HyperEVM, Worldchain

### Step 5: Final validation

Run `dbt compile` for ALL modified models and diff every compiled SQL file against the current compiled output. There should be zero differences in the generated SQL.

---

## Verification Checklist

For each model, verify compiled SQL produces identical hash expression:

- [ ] `dbt compile -s bronze_ethereum_blocks` -- diff compiled hash against current (includes builder fields)
- [ ] `dbt compile -s bronze_avalanche_blocks` -- diff compiled hash against current (Flipside non-Ethereum)
- [ ] `dbt compile -s bronze_bsc_blocks` -- diff compiled hash against current
- [ ] `dbt compile -s bronze_optimism_blocks` -- diff compiled hash against current
- [ ] `dbt compile -s bronze_plasma_blocks` -- diff compiled hash against current (Goldsky)
- [ ] `dbt compile -s bronze_abstract_blocks` -- diff compiled hash against current
- [ ] `dbt compile -s bronze_hyperevm_blocks` -- diff compiled hash against current
- [ ] `dbt compile -s bronze_worldchain_blocks` -- diff compiled hash against current
- [ ] `dbt compile -s bronze_tempo_blocks` -- diff compiled hash against current
- [ ] `dbt compile -s bronze_ethereum_events` -- diff compiled hash against current (Flipside)
- [ ] `dbt compile -s bronze_avalanche_events` -- diff
- [ ] `dbt compile -s bronze_bsc_events` -- diff
- [ ] `dbt compile -s bronze_optimism_events` -- diff
- [ ] `dbt compile -s bronze_kaia_events` -- diff (Dune)
- [ ] `dbt compile -s bronze_plasma_events` -- diff (Goldsky)
- [ ] `dbt compile -s bronze_abstract_events` -- diff
- [ ] `dbt compile -s bronze_hyperevm_events` -- diff
- [ ] `dbt compile -s bronze_hyperevm_backfill_events` -- diff
- [ ] `dbt compile -s bronze_hyperevm_missing_events` -- diff
- [ ] `dbt compile -s bronze_worldchain_events` -- diff
- [ ] `dbt compile -s bronze_tempo_events` -- diff
- [ ] `dbt compile -s bronze_ethereum_traces` -- diff (Flipside)
- [ ] `dbt compile -s bronze_avalanche_traces` -- diff
- [ ] `dbt compile -s bronze_bsc_traces` -- diff
- [ ] `dbt compile -s bronze_optimism_traces` -- diff
- [ ] `dbt compile -s bronze_kaia_traces` -- diff (Dune)
- [ ] `dbt compile -s bronze_plasma_traces` -- diff (Goldsky)
- [ ] `dbt compile -s bronze_hyperevm_traces` -- diff
- [ ] `dbt compile -s bronze_worldchain_traces` -- diff
- [ ] Verify `bronze_kaia_blocks` was NOT modified (remains inline)
- [ ] Verify `bronze_ethereum_genesis_transactions` was NOT modified (remains inline)
- [ ] Verify all 11 transactions models were NOT modified (remain inline)

---

## What NOT To Do

- **Do NOT change which fields are included in the hash** -- this would invalidate all existing hashes and trigger full table rebuilds on every incremental run. Each model's hash must compile to character-for-character identical SQL.
- **Do NOT change the `coalesce(..., '')` wrapping pattern** -- omitting the coalesce would change NULL handling and produce different hash values.
- **Do NOT change the `::varchar` casting** -- removing or altering the cast would change the string representation and produce different hashes.
- **Do NOT change field order** -- `concat_ws` is order-dependent. Swapping `gas_used` and `gas_limit` would produce a different hash even with the same values.
- **Do NOT add the `lower()` call inside the macro for fields that are not lowered in the original** -- e.g., the blocks macro applies `lower()` only to `miner_col`, not to all fields.
- **Do NOT attempt to create a transactions hash macro** -- the variation across 5+ patterns (Flipside L1, Flipside L2, Goldsky L1, Goldsky L2, Dune, genesis) makes a single macro more complex than the inline code. Defer to a future phase.
- **Do NOT attempt to "unify" Kaia blocks into the blocks macro** -- it would require a conditional that skips `tx_count`, adding complexity for a single model.
- **Do NOT run these models in production (`--target prod`)** -- only compile and verify. The refactored models produce identical SQL, so no production run is needed beyond the normal schedule.
- **Do NOT modify the `normalize_numeric_for_hash` macro** -- it is used by transactions models (which are not being refactored here) and must remain untouched.
