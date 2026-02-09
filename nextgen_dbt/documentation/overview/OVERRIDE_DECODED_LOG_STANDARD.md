# Override Decoded Log Standard

This document defines the standard for creating `override_decoded_log` columns that bypass the UDF-based event decoding.

> **Implementation guide:** For step-by-step migration instructions (medallion layer flow, schema.yml templates, hash computation), see `.claude/commands/migrate-chain.md` **Phase 4.5.6**.

## The Golden Rule

> **`override_decoded_log` must produce the EXACT same flat JSON structure that `decode_evm_event_log_v5` would produce for the event's `topic_0`.**

This ensures seamless downstream processing in `fact_evm_decoded_events` and standardized token transfer models.

## Override Pattern Columns

| Column | Type | Standard | Purpose |
|--------|------|----------|---------|
| `has_override` | BOOLEAN | `FALSE` in Bronze (never `NULL`) | `TRUE` when override should bypass UDF decoding |
| `override_event_type` | VARCHAR | `NULL` in Bronze | Identifies the source (e.g., `'genesis_dai'`, `'tip20_transfer'`) |
| `override_decoded_log` | VARIANT | `NULL` in Bronze | Flat JSON matching UDF output for the event's `topic_0` |

**`has_override` is always `FALSE` (not `NULL`) in Bronze regular events.** This was standardized for consistency so downstream `IFF(has_override, ...)` evaluates cleanly without NULL-handling.

## Standard Formats by Event Type

### Transfer Event

**topic_0:** `0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef`

```sql
object_construct(
    'from', <from_address>,
    'to', <to_address>,
    'value', <amount_raw>
) AS override_decoded_log
```

**Example - Genesis Transfer (Optimism):**
```sql
object_construct(
    'from', '0x0000000000000000000000000000000000000000',
    'to', to_address,
    'value', balance_raw
) AS override_decoded_log
```

**Example - TIP-20 Transfer (Tempo):**
```sql
object_construct(
    'from', lower(ct.sender),
    'to', lower(ct.recipient),
    'value', ct.amount_converted
) AS override_decoded_log
```

### Approval Event

**topic_0:** `0x8c5be1e5ebec7d5bd14f71427d1e84f3dd0314c0f7b2291e5b200ac8c7c3b925`

```sql
object_construct(
    'owner', <owner_address>,
    'spender', <spender_address>,
    'value', <amount_raw>
) AS override_decoded_log
```

### Custom Events

For non-standard events, match the ABI-defined parameter names exactly as the UDF would return them.

## Override Patterns

### Pattern 1: Synthetic Events (e.g., Optimism Genesis)

Creates NEW rows in Bronze with `has_override = TRUE`, then UNION ALL'd in Silver.

**Characteristics:**
- Bronze model creates complete synthetic event rows with `has_override = TRUE`
- `topic_0` must be set explicitly to the correct event signature
- Silver layer UNIONs synthetic events with regular events
- Used for pre-chain data (genesis balances, L1 bridge state)

**Reference files:**
- `nextgen_dbt/models/chains/evm/optimism/flipside/bronze/bronze_optimism_genesis_dai_transfers.sql`
- `nextgen_dbt/models/chains/evm/optimism/flipside/silver/silver_optimism_events.sql`

### Pattern 2: Event Enrichment (e.g., Tempo TIP-20)

LEFT JOINs decoded data to existing events in Silver.

**Characteristics:**
- Bronze model creates `override_decoded_log` in a dedicated transfer model
- Silver model LEFT JOINs the transfer model to events and computes `has_override` from join match
- `topic_0` inherited from the original event
- Used for enshrined token standards not decodable via standard ABI

**Silver layer pattern (simplified expressions):**
```sql
tip20.transaction_hash IS NOT NULL as has_override,
IFF(tip20.transaction_hash IS NOT NULL, 'tip20_transfer', NULL) as override_event_type,
tip20.override_decoded_log,
```

**Reference files:**
- `nextgen_dbt/models/chains/evm/tempo/goldsky/bronze/bronze_tempo_tip20_transfers.sql`
- `nextgen_dbt/models/chains/evm/tempo/goldsky/silver/silver_tempo_events.sql`

## Hash Computation

**Use `source_row_hash` chaining, not JSON serialization.** Hashing `override_decoded_log::varchar` forces Snowflake to serialize the VARIANT to a string on every row — a performance tax on large tables.

```sql
-- CORRECT: Hash chain (efficient)
md5(concat_ws('|',
    e.source_row_hash,
    coalesce(tip20.source_row_hash, '')  -- Chain upstream hash
)) as source_row_hash

-- AVOID: JSON serialization (expensive)
md5(concat_ws('|',
    ...,
    coalesce(override_decoded_log::varchar, '')
)) as source_row_hash
```

## Adding New Override Types

1. **Determine event type** - What `topic_0` does the event use?
2. **Look up expected schema** - Check `dim_events_silver.event_info` or decode a sample event
3. **Create override with matching flat JSON** - Use same keys as UDF output
4. **Set `has_override = TRUE`** and a descriptive `override_event_type`
5. **Choose the right pattern** - Synthetic (UNION ALL) for new rows, Enrichment (LEFT JOIN) for existing events
6. **Test the output** - Verify `decoded_events` processes the override correctly

## Key Differences from UDF Output

The override **must match** the UDF output in:
- Key names (e.g., `from`, `to`, `value` for Transfer)
- Data types (addresses as lowercase hex strings, amounts as numbers)

The override **does not need to include**:
- The full nested structure that raw UDF output might have
- Any metadata fields the UDF adds

## Downstream Consumption

`fact_evm_decoded_events` checks `has_override` and uses `override_decoded_log` directly:

```sql
IFF(has_override, override_decoded_log, decode_evm_event_log_v5(...)) AS decoded_log
```

This allows override data to flow seamlessly through the pipeline without special handling in each downstream model.
