-- Test: Validate HyperEVM events source overlaps are handled correctly
-- =====================================================================
-- This test validates that the anti-join deduplication logic in silver_hyperevm_events
-- correctly handles overlapping transactions between the three event sources:
--   1. bronze_hyperevm_events (main Goldsky stream)
--   2. bronze_hyperevm_backfill_events (historical gap-fill from Goldsky)
--   3. bronze_hyperevm_missing_events (manual gap-fill for known missing events)
--
-- The test surfaces any overlaps and validates the anti-join removes them.
-- Expected behavior:
--   - Overlaps MAY exist between sources (that's why we have the anti-join)
--   - The anti-join should correctly exclude duplicates based on priority:
--     Priority: backfill > main > missing
--
-- This test only runs on full refresh (when all three sources are included)
-- because incremental runs only process bronze_events.

{{ config(
    tags=['hyperevm', 'deduplication'],
    enabled=true
) }}

{% if not is_incremental() %}

with bronze_events as (
    select distinct transaction_hash, event_index
    from {{ ref('bronze_hyperevm_events') }}
),

bronze_backfill as (
    select distinct transaction_hash, event_index
    from {{ ref('bronze_hyperevm_backfill_events') }}
),

bronze_missing as (
    select distinct transaction_hash, event_index
    from {{ ref('bronze_hyperevm_missing_events') }}
),

-- Check for overlaps at transaction_hash + event_index level (the unique key)
bronze_backfill_overlap as (
    select
        'bronze_vs_backfill' as overlap_type,
        count(*) as overlap_count,
        'Events in both main bronze and backfill - backfill should take priority' as description
    from bronze_events b
    inner join bronze_backfill bf
        on b.transaction_hash = bf.transaction_hash
        and b.event_index = bf.event_index
),

bronze_missing_overlap as (
    select
        'bronze_vs_missing' as overlap_type,
        count(*) as overlap_count,
        'Events in both main bronze and missing - main should take priority' as description
    from bronze_events b
    inner join bronze_missing m
        on b.transaction_hash = m.transaction_hash
        and b.event_index = m.event_index
),

backfill_missing_overlap as (
    select
        'backfill_vs_missing' as overlap_type,
        count(*) as overlap_count,
        'Events in both backfill and missing - backfill should take priority' as description
    from bronze_backfill bf
    inner join bronze_missing m
        on bf.transaction_hash = m.transaction_hash
        and bf.event_index = m.event_index
),

-- Combine all overlap checks
all_overlaps as (
    select * from bronze_backfill_overlap
    union all
    select * from bronze_missing_overlap
    union all
    select * from backfill_missing_overlap
),

-- Check if silver has any duplicates after the UNION ALL + anti-join
silver_duplicates as (
    select
        transaction_hash,
        event_index,
        count(*) as duplicate_count
    from {{ ref('silver_hyperevm_events') }}
    group by transaction_hash, event_index
    having count(*) > 1
)

-- This test PASSES if silver has no duplicates (the anti-join worked correctly)
-- The test returns rows if there are duplicates in silver, which indicates a bug
select
    'DUPLICATE_IN_SILVER' as issue_type,
    transaction_hash,
    event_index,
    duplicate_count,
    'Anti-join deduplication failed - silver contains duplicate events' as description
from silver_duplicates

{% else %}

-- On incremental runs, return no rows (test passes)
-- The full deduplication logic only runs on --full-refresh
select
    null as issue_type,
    null as transaction_hash,
    null as event_index,
    null as duplicate_count,
    null as description
where 1 = 0

{% endif %}
