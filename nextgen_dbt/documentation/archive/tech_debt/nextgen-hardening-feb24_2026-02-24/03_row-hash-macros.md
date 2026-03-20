# Phase 3: Extract Row Hashing into Per-Type Macros

**PR Title:** `refactor: extract row hashing into per-type macros`
**Risk:** Medium | **Effort:** Medium | **Files Modified:** ~97 (4 new macro files + 93 bronze models updated)

**Items Addressed:**
- **TD-09**: The `md5(concat_ws('|', coalesce(field, ''), ...)) as source_row_hash` pattern is copy-pasted across 94 bronze models. Each fact type (events, transactions, blocks, traces) uses the same field set within its provider family, with chain-specific extensions for additional_chain_metadata fields.

---

## Current State

Every bronze model contains a hand-written `md5(concat_ws('|', ...))` block that hashes mutable content fields for incremental change detection. The field sets fall into 4 fact types x 3 providers = 12 distinct patterns, but with a stable core per fact type:

### Events (27 files)
| Provider | Core fields | Extra fields | File count |
|----------|------------|--------------|------------|
| Flipside | contract_address, origin_from_address, origin_to_address, topic_0-3, data | -- | 7 |
| Goldsky | contract_address, split_part(topics,',',1-4), data | -- | 16 |
| Dune | CONTRACT_ADDRESS_HEX, TX_FROM_HEX, TX_TO_HEX, TOPIC0-3_HEX, DATA_HEX | -- | 3 |
| Epoch rewards | contract_address, topics[0-3], data | No tx_from/tx_to (synthetic) | 1 |

### Transactions (26 files)
| Provider | Core fields | Chain-specific extras | File count |
|----------|------------|----------------------|------------|
| Flipside | from_address, to_address, value_precise_raw, input_data, gas_used, gas_limit, tx_fee, tx_fee_precise, gas_price, effective_gas_price, max_fee_per_gas, max_priority_fee_per_gas, access_list, y_parity | ETH: blob fields, authorization_list; BSC: blob fields; ARB: timeboosted, l1_block_number, gas_used_for_l1; OPT: l1_fee fields | 7+1 genesis |
| Goldsky | from_address, to_address, value_converted, input, gas_used_converted, gas_limit_converted, tx_fee calc, gas_price_converted, effective_gas_price_converted, max_fee_per_gas_converted, max_priority_fee_per_gas_converted, max_fee_per_blob_gas_converted, receipt_contract_address, L1 fee fields | L1 fields vary by chain | 13+1 (celo_l1) |
| Dune | from_hex, to_hex, value_binary, data_hex, gas_used, gas_limit, tx_fee calc, gas_price, max_fee_per_gas, max_priority_fee_per_gas, access_list | Kaia: fee_payer, priority_fee_per_gas | 3 |

### Blocks (23 files)
| Provider | Core fields | Chain-specific extras | File count |
|----------|------------|----------------------|------------|
| Flipside | tx_count, gas_used, gas_limit, size, miner, base_fee_per_gas | ETH: blob fields, builder enrichment | 7 |
| Goldsky | transaction_count, gas_used_converted, gas_limit_converted, size_converted, miner, base_fee_per_gas_converted | -- | 13 |
| Dune | tx_count, gas_used, gas_limit, size, miner, base_fee_per_gas | -- | 3 |

### Traces (18 files)
| Provider | Core fields | File count |
|----------|------------|------------|
| Flipside | from_address, to_address, value_precise_raw, input, output, type, gas, gas_used | 7 |
| Goldsky | from_address, to_address, value_converted, input, output, type (coalesce of trace_type/call_type), gas_converted, gas_used_converted | 7 |
| Dune | from_hex, to_hex, value_binary, data_hex, gas_used, gas_limit, type | 4 |

---

## Implementation

### Step 1: Create Macro File

Create `macros/helpers/build_source_row_hash.sql` containing 4 type-specific macros. Each macro produces the full `md5(concat_ws('|', ...)) as source_row_hash` expression including the column alias.

#### Events Hash Macro

```sql
{% macro build_events_row_hash(provider, alias='e', extra_fields=[]) %}
{#-
    Build source_row_hash for bronze event models.

    Hashes mutable/correctable content fields only:
    - contract_address, tx_from_address, tx_to_address (addresses)
    - topic_0 through topic_3 (indexed parameters)
    - data (non-indexed parameters)

    Provider variations:
    - flipside: Fields are pre-named columns (e.topic_0, etc.)
    - goldsky: Topics are comma-separated string, must use split_part()
    - dune: Columns use _HEX suffix naming convention
    - epoch_rewards: Topics from VARIANT array subscript (topics[0], etc.)
      No tx_from/tx_to (synthetic events have no parent transaction)

    Args:
        provider: 'flipside', 'goldsky', 'dune', or 'epoch_rewards'
        alias: Table alias (default 'e')
        extra_fields: Additional coalesce(..., '') expressions to append
                      (reserved for future chain-specific extensions)
-#}
md5(concat_ws('|',
    {%- if provider == 'flipside' %}
    coalesce(lower({{ alias }}.contract_address), ''),
    coalesce(lower({{ alias }}.origin_from_address), ''),
    coalesce(lower({{ alias }}.origin_to_address), ''),
    coalesce({{ alias }}.topic_0, ''),
    coalesce({{ alias }}.topic_1, ''),
    coalesce({{ alias }}.topic_2, ''),
    coalesce({{ alias }}.topic_3, ''),
    coalesce({{ alias }}.data, '')
    {%- elif provider == 'goldsky' %}
    coalesce(lower({{ alias }}.contract_address), ''),
    coalesce(nullif(split_part({{ alias }}.topics, ',', 1), ''), ''),
    coalesce(nullif(split_part({{ alias }}.topics, ',', 2), ''), ''),
    coalesce(nullif(split_part({{ alias }}.topics, ',', 3), ''), ''),
    coalesce(nullif(split_part({{ alias }}.topics, ',', 4), ''), ''),
    coalesce({{ alias }}.data, '')
    {%- elif provider == 'dune' %}
    coalesce(lower({{ alias }}.CONTRACT_ADDRESS_HEX), ''),
    coalesce(lower({{ alias }}.TX_FROM_HEX), ''),
    coalesce(lower({{ alias }}.TX_TO_HEX), ''),
    coalesce({{ alias }}.TOPIC0_HEX, ''),
    coalesce({{ alias }}.TOPIC1_HEX, ''),
    coalesce({{ alias }}.TOPIC2_HEX, ''),
    coalesce({{ alias }}.TOPIC3_HEX, ''),
    coalesce({{ alias }}.DATA_HEX, '')
    {%- elif provider == 'epoch_rewards' %}
    coalesce(lower({{ alias }}.contract_address), ''),
    coalesce({{ alias }}.topics[0]::varchar, ''),
    coalesce({{ alias }}.topics[1]::varchar, ''),
    coalesce({{ alias }}.topics[2]::varchar, ''),
    coalesce({{ alias }}.topics[3]::varchar, ''),
    coalesce({{ alias }}.data, '')
    {%- endif %}
    {%- for field in extra_fields %},
    {{ field }}
    {%- endfor %}
)) as source_row_hash
{% endmacro %}
```

**Celo `address` field note:** Celo's Goldsky events use `re.address` instead of `re.contract_address` in the RAW layer. However, the hash references `re.address` via `lower({{ alias }}.contract_address)`. Since Celo's hash currently uses `lower(re.address)`, the Celo model must continue to pass `address` explicitly. Two options:
1. Rename the raw field to `contract_address` upstream in the Bronze CTE before hashing (preferred -- this is already done in the SELECT list as `lower(re.address) as contract_address`)
2. Use a parameter override: `contract_address_field='address'`

Option 1 is cleaner. In the Celo model, move the hash into the `events_with_hash` CTE where `contract_address` is already aliased. This is the existing pattern -- the hash references `re.address` (the raw field), but after this refactor it would reference the aliased output. **The compiled SQL must remain identical**, so verify by diffing.

#### Traces Hash Macro

```sql
{% macro build_traces_row_hash(provider, alias='r', extra_fields=[]) %}
{#-
    Build source_row_hash for bronze trace models.

    Hashes mutable/correctable content fields only:
    - from_address, to_address (trace addresses)
    - value_precise_raw or value_converted (trace value)
    - input, output (trace execution data)
    - type (trace operation type)
    - gas, gas_used (gas calculations)

    Provider variations:
    - flipside: Uses value_precise_raw (VARCHAR), type is direct column
    - goldsky: Uses value_converted (numeric from hex), type = coalesce(trace_type, call_type)
    - dune: Uses value_binary (hex string), columns use _hex suffix
-#}
md5(concat_ws('|',
    {%- if provider == 'flipside' %}
    coalesce(lower({{ alias }}.from_address), ''),
    coalesce(lower({{ alias }}.to_address), ''),
    coalesce({{ alias }}.value_precise_raw::varchar, ''),
    coalesce({{ alias }}.input, ''),
    coalesce({{ alias }}.output, ''),
    coalesce({{ alias }}.type, ''),
    coalesce({{ alias }}.gas::varchar, ''),
    coalesce({{ alias }}.gas_used::varchar, '')
    {%- elif provider == 'goldsky' %}
    coalesce(lower({{ alias }}.from_address), ''),
    coalesce(lower({{ alias }}.to_address), ''),
    coalesce({{ alias }}.value_converted::varchar, ''),
    coalesce({{ alias }}.input, ''),
    coalesce({{ alias }}.output, ''),
    coalesce(coalesce({{ alias }}.trace_type, {{ alias }}.call_type), ''),
    coalesce({{ alias }}.gas_converted::varchar, ''),
    coalesce({{ alias }}.gas_used_converted::varchar, '')
    {%- elif provider == 'dune' %}
    coalesce(lower({{ alias }}.from_hex), ''),
    coalesce(lower({{ alias }}.to_hex), ''),
    coalesce({{ alias }}.value_binary::varchar, ''),
    coalesce({{ alias }}.data_hex, ''),
    coalesce({{ alias }}.gas_used::varchar, ''),
    coalesce({{ alias }}.gas_limit::varchar, ''),
    coalesce({{ alias }}.type, '')
    {%- endif %}
    {%- for field in extra_fields %},
    {{ field }}
    {%- endfor %}
)) as source_row_hash
{% endmacro %}
```

#### Blocks and Transactions Macros

Blocks and transactions have **too much chain-specific variation** in hash fields to fit cleanly into a simple provider-dispatched macro. Instead, use a **core + extras** pattern:

```sql
{% macro build_blocks_row_hash(provider, alias='rb', extra_fields=[]) %}
{#-
    Build source_row_hash for bronze block models.

    Core fields (all providers): transaction_count, gas_used, gas_limit, size, miner, base_fee_per_gas
    Append chain-specific fields via extra_fields parameter.

    Provider variations:
    - flipside: Direct column names (rb.tx_count, rb.gas_used, etc.)
    - goldsky: Converted column names (cb.gas_used_converted, cb.size_converted, etc.)
    - dune: Mixed naming (rt.tx_count, rt.gas_used, etc.)
-#}
md5(concat_ws('|',
    {%- if provider == 'flipside' %}
    coalesce({{ alias }}.tx_count::varchar, ''),
    coalesce({{ alias }}.gas_used::varchar, ''),
    coalesce({{ alias }}.gas_limit::varchar, ''),
    coalesce({{ alias }}.size::varchar, ''),
    coalesce(lower({{ alias }}.miner), ''),
    coalesce({{ alias }}.base_fee_per_gas::varchar, '')
    {%- elif provider == 'goldsky' %}
    coalesce({{ alias }}.transaction_count::varchar, ''),
    coalesce({{ alias }}.gas_used_converted::varchar, ''),
    coalesce({{ alias }}.gas_limit_converted::varchar, ''),
    coalesce({{ alias }}.size_converted::varchar, ''),
    coalesce(lower({{ alias }}.miner), ''),
    coalesce({{ alias }}.base_fee_per_gas_converted::varchar, '')
    {%- elif provider == 'dune' %}
    coalesce({{ alias }}.tx_count::varchar, ''),
    coalesce({{ alias }}.gas_used::varchar, ''),
    coalesce({{ alias }}.gas_limit::varchar, ''),
    coalesce({{ alias }}.size::varchar, ''),
    coalesce(lower({{ alias }}.miner), ''),
    coalesce({{ alias }}.base_fee_per_gas::varchar, '')
    {%- endif %}
    {%- for field in extra_fields %},
    {{ field }}
    {%- endfor %}
)) as source_row_hash
{% endmacro %}
```

```sql
{% macro build_transactions_row_hash(provider, alias='t', extra_fields=[]) %}
{#-
    Build source_row_hash for bronze transaction models.

    Core fields vary significantly by provider. Chain-specific fields
    (blob data, L1 fees, Arbitrum fields, Kaia delegation fees) are
    passed via extra_fields.

    Provider variations:
    - flipside: Standard Flipside column names, uses normalize_numeric_for_hash
    - goldsky: Uses _converted suffix columns from hex conversion CTE
    - dune: Uses _hex suffix columns, Dune-specific naming
-#}
md5(concat_ws('|',
    {%- if provider == 'flipside' %}
    coalesce(lower({{ alias }}.from_address), ''),
    coalesce(lower({{ alias }}.to_address), ''),
    coalesce({{ alias }}.value_precise_raw::varchar, ''),
    coalesce({{ alias }}.input_data, ''),
    coalesce({{ alias }}.gas_used::varchar, ''),
    coalesce({{ alias }}.gas_limit::varchar, ''),
    {{ normalize_numeric_for_hash(alias ~ '.tx_fee', precision=18) }},
    coalesce({{ alias }}.tx_fee_precise::varchar, ''),
    {{ normalize_numeric_for_hash(alias ~ '.gas_price', precision=9) }},
    {{ normalize_numeric_for_hash(alias ~ '.effective_gas_price', precision=9) }},
    {{ normalize_numeric_for_hash(alias ~ '.max_fee_per_gas', precision=9) }},
    {{ normalize_numeric_for_hash(alias ~ '.max_priority_fee_per_gas', precision=9) }},
    coalesce({{ alias }}.access_list::varchar, ''),
    coalesce({{ alias }}.y_parity::varchar, '')
    {%- elif provider == 'goldsky' %}
    coalesce(lower({{ alias }}.from_address), ''),
    coalesce(lower({{ alias }}.to_address), ''),
    coalesce({{ alias }}.value_converted::varchar, ''),
    coalesce({{ alias }}.input, ''),
    coalesce({{ alias }}.gas_used_converted::varchar, ''),
    coalesce({{ alias }}.gas_limit_converted::varchar, ''),
    {{ normalize_numeric_for_hash(alias ~ '.gas_used_converted * coalesce(' ~ alias ~ '.effective_gas_price_converted, ' ~ alias ~ '.gas_price_converted) / 1e18', precision=18) }},
    coalesce(({{ alias }}.gas_used_converted * coalesce({{ alias }}.effective_gas_price_converted, {{ alias }}.gas_price_converted))::varchar, ''),
    coalesce({{ alias }}.gas_price_converted::varchar, ''),
    coalesce(coalesce({{ alias }}.effective_gas_price_converted, {{ alias }}.gas_price_converted)::varchar, ''),
    coalesce({{ alias }}.max_fee_per_gas_converted::varchar, ''),
    coalesce({{ alias }}.max_priority_fee_per_gas_converted::varchar, '')
    {%- elif provider == 'dune' %}
    coalesce(lower({{ alias }}.from_hex), ''),
    coalesce(lower({{ alias }}.to_hex), ''),
    coalesce({{ alias }}.value_binary::varchar, ''),
    coalesce({{ alias }}.data_hex, ''),
    coalesce({{ alias }}.gas_used::varchar, ''),
    coalesce({{ alias }}.gas_limit::varchar, ''),
    {{ normalize_numeric_for_hash(alias ~ '.gas_used * ' ~ alias ~ '.gas_price / 1e18', precision=18) }},
    {{ normalize_numeric_for_hash(alias ~ '.gas_used * ' ~ alias ~ '.gas_price', precision=0) }},
    {{ normalize_numeric_for_hash(alias ~ '.gas_price', precision=0) }},
    {{ normalize_numeric_for_hash(alias ~ '.gas_price', precision=0) }},
    {{ normalize_numeric_for_hash(alias ~ '.max_fee_per_gas', precision=0) }},
    {{ normalize_numeric_for_hash(alias ~ '.max_priority_fee_per_gas', precision=0) }}
    {%- endif %}
    {%- for field in extra_fields %},
    {{ field }}
    {%- endfor %}
)) as source_row_hash
{% endmacro %}
```

### Step 2: Replace Inline Hashing in All Bronze Models

#### Events Examples

**Flipside (7 files) -- before:**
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

**Flipside -- after:**
```sql
{{ build_events_row_hash('flipside', 'e') }}
```

**Goldsky (16 files) -- before:**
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

**Goldsky -- after:**
```sql
{{ build_events_row_hash('goldsky', 're') }}
```

**Dune (3 files) -- before:**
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

**Dune -- after:**
```sql
{{ build_events_row_hash('dune', 're') }}
```

**Celo epoch rewards (1 file) -- after:**
```sql
{{ build_events_row_hash('epoch_rewards', 're') }}
```

#### Transactions Examples

**Flipside core chains (polygon, avalanche, gnosis) -- after:**
```sql
{{ build_transactions_row_hash('flipside') }}
```

**Flipside with chain-specific extras (ethereum) -- after:**
```sql
{{ build_transactions_row_hash('flipside', extra_fields=[
    "coalesce(blob_gas_used::varchar, '')",
    normalize_numeric_for_hash('blob_gas_price', precision=9),
    normalize_numeric_for_hash('max_fee_per_blob_gas', precision=9),
    "coalesce(authorization_list::varchar, '')"
]) }}
```

**Flipside Arbitrum (special gas field names) -- after:**
```sql
{# Arbitrum uses gas_price_bid/gas_price_paid instead of gas_price/effective_gas_price #}
{# Must use explicit hash instead of macro due to different column names #}
{{ build_transactions_row_hash('flipside', extra_fields=[
    "coalesce(timeboosted::varchar, '')",
    "coalesce(l1_block_number::varchar, '')",
    "coalesce(gas_used_for_l1::varchar, '')"
]) }}
```

**IMPORTANT for Arbitrum:** The Flipside transactions macro uses `gas_price` and `effective_gas_price` in the normalize_numeric_for_hash calls, but Arbitrum's raw fields are `gas_price_bid` and `gas_price_paid`. Two options:
1. Add a parameter override: `gas_price_field='gas_price_bid', effective_gas_price_field='gas_price_paid'`
2. Keep Arbitrum as an explicit inline hash (it already differs enough to justify this)

**Recommendation:** Option 1 adds complexity for a single chain. Use option 2 -- keep Arbitrum's transaction hash inline with a comment explaining the deviation. This reduces the Flipside transaction macro adoption to 6 of 7 chains (still a large win) while avoiding premature abstraction.

**Goldsky (13 files + Celo L1) -- after:**
```sql
{{ build_transactions_row_hash('goldsky', 'ct', extra_fields=[
    "coalesce(ct.max_fee_per_blob_gas_converted::varchar, '')",
    "coalesce(lower(ct.receipt_contract_address), '')",
    "coalesce(ct.l1_fee_converted::varchar, '')",
    "coalesce(ct.l1_gas_used_converted::varchar, '')",
    "coalesce(ct.l1_gas_price_converted::varchar, '')",
    "coalesce(ct.l1_fee_scalar_converted::varchar, '')",
    "coalesce(ct.l1_blob_base_fee_converted::varchar, '')",
    "coalesce(ct.receipt_l1_blob_base_fee_scalar::varchar, '')",
    "coalesce(ct.receipt_l1_base_fee_scalar::varchar, '')"
]) }}
```

**Note:** Goldsky L2 chains (Ink, Soneium, Unichain, etc.) all have L1 fee fields in their hash. L1 chains (Berachain) omit them. The extra_fields parameter handles this naturally -- each model passes only the fields it has.

#### Blocks Examples

**Flipside Ethereum (builder enrichment) -- after:**
```sql
{{ build_blocks_row_hash('flipside', 'rb', extra_fields=[
    "coalesce(rb.blob_gas_used::varchar, '')",
    "coalesce(rb.excess_blob_gas::varchar, '')",
    "coalesce(bt.builder_name, '')",
    "coalesce(bt.builder_censors, '')",
    "coalesce(bt.builder_entity, '')",
    "coalesce(bt.builder_category, '')"
]) }}
```

**Goldsky standard (majority of chains) -- after:**
```sql
{{ build_blocks_row_hash('goldsky', 'cb') }}
```

#### Traces Examples

**Flipside -- after:**
```sql
{{ build_traces_row_hash('flipside', 'r') }}
```

**Goldsky -- after:**
```sql
{{ build_traces_row_hash('goldsky', 'ct') }}
```

### Step 3: Handle Special Cases

The following models require special attention during the replacement:

| Model | Issue | Action |
|-------|-------|--------|
| `bronze_celo_epoch_reward_events.sql` | Synthetic events, no tx_from/tx_to, topics from VARIANT array | Use `build_events_row_hash('epoch_rewards', 're')` |
| `bronze_celo_events.sql` | Uses `re.address` instead of `re.contract_address` in hash | Hash references `re.address` in the raw field; since the hash is inside `events_with_hash` CTE where `address` is aliased to `contract_address`, verify the macro's `lower(re.contract_address)` compiles to `lower(re.address)` -- it will NOT because the alias references the raw source. **Must restructure**: compute hash from the aliased CTE (wrap in a sub-CTE), or pass `contract_address_field` parameter |
| `bronze_ethereum_genesis_transactions.sql` | Genesis block special case | Verify hash field set matches standard Flipside transactions |
| `bronze_celo_l1_transactions.sql` | Celo L1 era transactions | Verify hash field set matches standard Goldsky transactions |
| `bronze_hyperevm_backfill_events.sql` | Backfill -- same hash as main HyperEVM events | Use `build_events_row_hash('goldsky', 're')` |
| `bronze_hyperevm_missing_events.sql` | Gap-fill events | Verify same pattern as main, use macro |
| `bronze_arbitrum_transactions.sql` | gas_price_bid/gas_price_paid naming | Keep inline hash (see Arbitrum note above) |

### Step 4: Remove Verbose Hash Comments

Each bronze model currently has 20-30 lines of comments explaining the hash field inclusion/exclusion rationale. After macro extraction:

1. **Keep a 1-line comment** referencing the macro:
   ```sql
   -- Row hash for change detection (see build_events_row_hash macro for field rationale)
   {{ build_events_row_hash('flipside', 'e') }}
   ```

2. **Move the detailed rationale** into the macro's docstring (already included in the Jinja `{#- ... -#}` block above).

3. **Do NOT delete the comments in this PR** if the diff is already large. Can be done as a follow-up within the same PR or as a separate cleanup.

---

## Dependencies

- **Phase 2 must be complete** -- both Phase 2 (chain_assignment macro) and Phase 3 touch the same bronze model files. Merging simultaneously would cause conflicts.
- **Phase 3 blocks Phase 4** -- Phase 4 (topic/gas macros) also modifies bronze files. Must be sequential.

---

## File Inventory

### New Files (4)

| File | Purpose |
|------|---------|
| `macros/helpers/build_source_row_hash.sql` | Contains all 4 hash macros (events, transactions, blocks, traces) |

**Alternative:** Split into 4 separate files (`build_events_row_hash.sql`, etc.) if the single file exceeds ~200 lines. Recommendation: single file for discoverability, since all 4 macros serve the same purpose.

### Modified Files (93)

| Fact Type | Count | Provider Breakdown |
|-----------|-------|--------------------|
| Events | 27 | 7 Flipside + 16 Goldsky + 3 Dune + 1 epoch rewards |
| Transactions | 25 | 7 Flipside (6 macro + 1 Arbitrum inline) + 1 genesis + 14 Goldsky + 3 Dune |
| Blocks | 23 | 7 Flipside + 13 Goldsky + 3 Dune |
| Traces | 18 | 7 Flipside + 7 Goldsky + 4 Dune |
| **Total** | **93** | |

---

## Verification

### Compile-Time Verification

For each fact type, pick 3 chains across different providers and verify compiled SQL produces identical hash expressions:

```bash
cd ~/dbt/nextgen_dbt && source syncenv

# Events
dbt compile -s bronze_ethereum_events bronze_ink_events bronze_kaia_events bronze_celo_epoch_reward_events

# Transactions
dbt compile -s bronze_ethereum_transactions bronze_ink_transactions bronze_kaia_transactions bronze_arbitrum_transactions

# Blocks
dbt compile -s bronze_ethereum_blocks bronze_ink_blocks bronze_kaia_blocks

# Traces
dbt compile -s bronze_ethereum_traces bronze_ink_traces bronze_kaia_traces
```

### Diff Verification

Before starting the refactor:
1. Compile all bronze models and save output:
   ```bash
   dbt compile -s tag:bronze --target dev 2>/dev/null
   cp -r target/compiled/nextgen_dbt/models/chains /tmp/pre_refactor_compiled
   ```

2. After refactoring, recompile and diff:
   ```bash
   dbt compile -s tag:bronze --target dev 2>/dev/null
   diff -rq target/compiled/nextgen_dbt/models/chains /tmp/pre_refactor_compiled
   ```

3. **Any difference in compiled SQL is a bug.** The hash expressions in compiled output must be character-for-character identical.

### Spot-Check Strategy

For the top 5 highest-traffic chains, run both old and new compiled SQL on a sample and compare hash outputs:

```sql
-- Pick a recent block range and verify row-level hash parity
-- (Only for dev validation, not automated testing)
SELECT transaction_hash, event_index, source_row_hash
FROM BRONZE.ETHEREUM.FACT_EVENTS
WHERE block_date = CURRENT_DATE - 1
LIMIT 100;
```

---

## What NOT To Do

1. **Don't change the hash field set** -- this is a pure extraction refactor. The compiled SQL output must be identical before and after. Any change to which fields are included in the hash would alter incremental behavior and force full refreshes.

2. **Don't try to make a single generic macro** -- the field sets differ meaningfully across fact types (events hash topics, transactions hash gas fields, traces hash input/output). A generic macro with conditional logic for every field would be harder to read than the current inline approach.

3. **Don't touch `bronze_celo_epoch_reward_events.sql`'s core hash logic** -- it correctly passes through `source_row_hash` from a synthetic source with no parent transaction. Use the dedicated `epoch_rewards` provider variant to handle its unique field set (no tx_from/tx_to).

4. **Don't rename `source_row_hash`** -- the column name is referenced downstream in `build_hash_based_filter`, gold models, silver models, and schema.yml test definitions. Renaming is tracked separately as TD-21.

5. **Don't add new fields to the hash** -- resist the temptation to "fix" the hash while extracting. Any field changes must be a separate PR with full-refresh coordination.

6. **Don't remove the `normalize_numeric_for_hash` calls** in transaction hashes -- they prevent spurious hash changes from float precision drift. The macro must incorporate them exactly as they appear today.

7. **Don't modify Goldsky event models' contract_address field name variations** (Celo uses `re.address`) -- handle via parameter or restructured CTE, not by renaming source columns.

---

## Rollback Plan

If issues are discovered post-merge:

1. **Revert the PR** -- since this is a pure refactoring with identical compiled output, reverting restores exact previous behavior.
2. **No data impact** -- row hashes are computed at query time, not stored in macro state. Reverting does not require any full refreshes.
3. **No downstream impact** -- gold and silver models reference `source_row_hash` column, not the macro. The column output is identical.

---

## Estimated Line-of-Code Impact

| Metric | Before | After | Delta |
|--------|--------|-------|-------|
| Total hash-related lines across 93 files | ~1,400 | ~190 | **-1,210** |
| Macro file | 0 | ~180 | +180 |
| Net change | -- | -- | **-1,030 lines** |

Comments (hash field rationale) account for ~800 additional lines that can optionally be trimmed to 1-line references, yielding up to **-1,800 net lines** if comments are consolidated.
