# Chain Migration Validation Report: Tempo

## Summary
- **Migration Date:** 2026-02-05
- **Last Validated:** 2026-02-09
- **Validator:** Claude Code
- **Status:** PASS
- **Branch:** nextgen/add-optimism

## Chain Overview

Tempo is a **new chain** (no legacy models exist). It uses **Goldsky** as the data provider and features a **Hypercore** virtual machine with TIP-20 transfer events that require special handling.

### Key Features: TIP-20 Transfer Override Pattern

**Problem Solved:** Tempo's TIP-20 transfer events are pre-decoded in a separate data source but need to be associated with raw events for downstream `fact_evm_decoded_events` processing.

**Solution Implemented:**
1. RAW layer extracts TIP-20 transfers from dedicated source
2. Bronze layer creates `override_decoded_log` with flat Transfer structure matching UDF output
3. Silver layer LEFT JOINs TIP-20 transfers to events, enriching matching events with override data
4. Gold layer passes through override columns for `fact_evm_decoded_events` to use

**Override Pattern (Enrichment):** Unlike Optimism's "synthetic events" pattern (which creates new rows), Tempo uses an "enrichment" pattern where existing events are enhanced with pre-decoded data via LEFT JOIN.

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Legacy Completeness | ✅ | New chain - no legacy to migrate |
| 2. Source Schema | ✅ | Goldsky sources verified |
| 3. Bronze Layer | ✅ | Includes TIP-20 transfers with override_decoded_log |
| 4. Silver Layer | ✅ | Events enriched via LEFT JOIN to TIP-20 |
| 5. Gold Layer | ✅ | Passes through override_decoded_log |
| 6. Schema.yml | ✅ | All 4 layers documented |
| 7. Project Config | ✅ | In chains_seed.csv; NOT in evm_chains (Hypercore VM) |
| 8. Chain Seed | ✅ | Tempo in chains_seed.csv |
| 9. Protocol Contracts | ⚠️ | None added yet (new chain) |
| 10. Compile Check | ⚠️ | Requires environment setup to verify |

## Model Structure

### RAW Layer (4 models)
- `raw_tempo_blocks.sql`
- `raw_tempo_transactions.sql`
- `raw_tempo_events.sql`
- `raw_tempo_tip20_transfers.sql` - Source for TIP-20 transfer data

### Bronze Layer (4 models)
- `bronze_tempo_blocks.sql`
- `bronze_tempo_transactions.sql`
- `bronze_tempo_events.sql` - Standard events with `FALSE as has_override` placeholder
- `bronze_tempo_tip20_transfers.sql` - Creates `override_decoded_log` with flat structure:
```sql
object_construct(
    'from', lower(ct.sender),
    'to', lower(ct.recipient),
    'value', ct.amount_converted
)::variant as override_decoded_log,
```

### Silver Layer (1 active model)
- `silver_tempo_blocks.sql` - DISABLED (direct Bronze→Gold)
- `silver_tempo_transactions.sql` - DISABLED (direct Bronze→Gold)
- `silver_tempo_events.sql` - **ACTIVE** - Enriches events with:
  - `tx_from_address`, `tx_to_address` from transactions
  - `has_override`, `override_event_type`, `override_decoded_log` from TIP-20 transfers

**Key Silver Events Logic:**
```sql
-- Override pattern (enrichment via LEFT JOIN)
tip20.transaction_hash IS NOT NULL as has_override,
IFF(tip20.transaction_hash IS NOT NULL, 'tip20_transfer', NULL) as override_event_type,
tip20.override_decoded_log,
```

### Gold Layer (3 models)
- `gold_tempo_blocks.sql`
- `gold_tempo_transactions.sql`
- `gold_tempo_events.sql` - Passes through override columns

## Schema.yml Documentation

All 4 schema.yml files exist and document the override columns:

| Layer | Override Documentation |
|-------|------------------------|
| Bronze | `has_override` as FALSE placeholder, `override_decoded_log` documented |
| Silver | Override columns documented with conditional not_null test |
| Gold | Override columns documented with TIP-20 context |

## Project Configuration

### chains_seed.csv
```
tempo,evm,eip155,4217,eip155:4217,USD,18,layer-1,smart-contracts,...
```

### dbt_project.yml
Tempo is **NOT** in the `evm_chains` variable - this is **intentional** because:
1. Tempo uses Hypercore VM (not standard EVM)
2. May require separate unified layer handling

## Override Pattern Comparison

| Aspect | Tempo (Enrichment) | Optimism (Synthetic) |
|--------|-------------------|---------------------|
| Pattern Type | LEFT JOIN enrichment | UNION ALL append |
| Where Applied | Silver layer | Bronze layer (genesis files) |
| Event Creation | No new events | Creates synthetic events |
| topic_0 Source | Inherited from existing event | Set explicitly in genesis |
| Use Case | Pre-decoded data for existing events | Genesis stablecoin balances |

## Post-Merge Commands

```bash
# After merging, run from ~/dbt/nextgen_dbt:

# Ensure environment is set up
source syncenv

# Build Tempo pipeline
dbt run -s chains.evm.tempo.goldsky.raw.* --full-refresh
dbt run -s chains.evm.tempo.goldsky.bronze.* --full-refresh
dbt run -s chains.evm.tempo.goldsky.silver.* --full-refresh
dbt run -s chains.evm.tempo.goldsky.gold.* --full-refresh

# Verify override pattern works
# (Look for rows where has_override = true)
```

## Validation SQL

```sql
-- Verify TIP-20 override enrichment in Silver
SELECT
    has_override,
    override_event_type,
    COUNT(*) as event_count
FROM SILVER.TEMPO.fact_events
GROUP BY 1, 2
ORDER BY 1 DESC;

-- Verify override structure matches UDF expected format
SELECT
    override_event_type,
    override_decoded_log:"from"::string as from_addr,
    override_decoded_log:"to"::string as to_addr,
    override_decoded_log:"value"::string as value_str
FROM SILVER.TEMPO.fact_events
WHERE has_override = true
LIMIT 5;
```

## Notes

1. **New chain - no legacy comparison needed**
2. **Hypercore VM** - Tempo uses Hypercore, not standard EVM
3. **TIP-20 is Tempo's native transfer standard** - Similar to ERC-20 but chain-specific
4. **Enrichment pattern** - Override data joined to existing events (not appended as synthetic events)
5. **Flat JSON standard** - `override_decoded_log` uses flat keys (`from`, `to`, `value`) matching UDF output

## Future Work

- [ ] Add protocol contracts for Tempo stablecoins/tokens
- [ ] Consider adding Tempo to unified layer (if Hypercore compatibility is resolved)
- [ ] Add legacy comparison tests (when/if legacy models are created)
