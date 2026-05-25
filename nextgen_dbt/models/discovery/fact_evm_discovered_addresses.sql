{% set lookback_days = get_lookback_days() %}
{% set only_run_chains_var = require_string_list(var('only_run_chains', []), 'only_run_chains') %}
{% do validate_chain_names(only_run_chains_var, 'only_run_chains') %}
{% set fully_backfill_chains_var = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains_var, 'fully_backfill_chains') %}

{{ config(
    alias="discovered_addresses",
    materialized="incremental",
    unique_key="artemis_address_id",
    incremental_strategy="merge",
    merge_exclude_columns=["first_seen_at", "ingested_at"],
    incremental_predicates=[
        build_chain_date_pred_filter(lookback_days, fully_backfill_chains_var, only_run_chains_var)
    ],
    post_hook=["{{ set_clustering_key(['artemis_chain_id', 'address']) }}"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    database="CORE",
    schema="DISCOVERY",
    group="core",
    enabled=false,
    tags=["discovery", "protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_discovery", false)
) }}

{#
    Discovered Addresses — pure address registry for all EVM chains.

    Grain: one row per (address, chain).
    Sources: GOLD.EVM.FACT_EVENTS, FACT_TRACES, FACT_TRANSACTIONS.

    This is an address universe only — no classification booleans.
    Classification (contract/eoa, token, factory, proxy, etc.) is produced
    by evidence models in discovery/evm/ and resolved by Foxxed onto dim_addresses.

    Source provenance (seen_in_events, seen_in_txs, seen_in_traces) is tracked
    so consumers can know which data sources contributed each address.

    Scan optimization: LATERAL FLATTEN + OBJECT_CONSTRUCT unpivots multiple
    address columns per source table in a single scan (7 scans → 3).

    Incremental: uses build_chain_date_cte_filter / build_chain_date_pred_filter
    macros for date+chain filtering with incremental predicates for target-side
    partition pruning on MERGE.

    Full refresh: scans all historical data (requires allow_full_refresh_discovery=true).

    Note: first_seen_at is protected by merge_exclude_columns on incremental runs,
    but has two edge cases:
      - A full refresh with backfill_date computes first_seen_at only from the
        backfill window, not true first-seen across all history.
      - Addresses missed in prior runs (partial backfills) get INSERT'd with
        first_seen_at from the current lookback window, not their true first
        appearance. A subsequent full refresh corrects this.
#}

with

-- =========================================================================
-- EVENTS: single scan via LATERAL FLATTEN
-- =========================================================================
event_addresses as (
    SELECT
        lower(f.value::string) as address,
        e.chain,
        ANY_VALUE(e.artemis_chain_id) as artemis_chain_id,
        ANY_VALUE(e.vm_type) as vm_type,
        TRUE as seen_in_events,
        FALSE as seen_in_txs,
        FALSE as seen_in_traces,
        MIN(e.block_timestamp) as first_seen_at,
        MAX(e.block_timestamp) as last_seen_at
    FROM {{ ref('fact_evm_events') }} e,
    LATERAL FLATTEN(input => OBJECT_CONSTRUCT(
        'contract', e.contract_address,
        'tx_from', e.tx_from_address,
        'tx_to', e.tx_to_address
    )) f
    WHERE e.event_removed = false
        AND {{ build_chain_date_cte_filter(lookback_days, fully_backfill_chains_var, 'e') }}
    GROUP BY 1, 2
),

-- =========================================================================
-- TRACES: single scan via LATERAL FLATTEN
-- =========================================================================
trace_addresses as (
    SELECT
        lower(f.value::string) as address,
        t.chain,
        ANY_VALUE(t.artemis_chain_id) as artemis_chain_id,
        ANY_VALUE(t.vm_type) as vm_type,
        FALSE as seen_in_events,
        FALSE as seen_in_txs,
        TRUE as seen_in_traces,
        MIN(t.block_timestamp) as first_seen_at,
        MAX(t.block_timestamp) as last_seen_at
    FROM {{ ref('fact_evm_traces') }} t,
    LATERAL FLATTEN(input => OBJECT_CONSTRUCT(
        'from', t.from_address,
        'to', t.to_address
    )) f
    WHERE {{ build_chain_date_cte_filter(lookback_days, fully_backfill_chains_var, 't') }}
        -- Exclude phantom to_addresses from failed CREATE/CREATE2 traces
        -- (contract was never deployed, but from_address deployer is still real)
        AND NOT (f.key = 'to' AND t.type IN ('CREATE', 'CREATE2') AND NOT t.trace_succeeded)
    GROUP BY 1, 2
),

-- =========================================================================
-- TRANSACTIONS: single scan via LATERAL FLATTEN
-- =========================================================================
tx_addresses as (
    SELECT
        lower(f.value::string) as address,
        t.chain,
        ANY_VALUE(t.artemis_chain_id) as artemis_chain_id,
        ANY_VALUE(t.vm_type) as vm_type,
        FALSE as seen_in_events,
        TRUE as seen_in_txs,
        FALSE as seen_in_traces,
        MIN(t.block_timestamp) as first_seen_at,
        MAX(t.block_timestamp) as last_seen_at
    FROM {{ ref('fact_evm_transactions') }} t,
    LATERAL FLATTEN(input => OBJECT_CONSTRUCT(
        'tx_from', t.from_address,
        'tx_to', t.to_address
    )) f
    WHERE {{ build_chain_date_cte_filter(lookback_days, fully_backfill_chains_var, 't') }}
    GROUP BY 1, 2
),

-- =========================================================================
-- Combine and deduplicate
-- =========================================================================
all_addresses as (
    SELECT * FROM event_addresses
    UNION ALL
    SELECT * FROM trace_addresses
    UNION ALL
    SELECT * FROM tx_addresses
),

address_base as (
    SELECT
        address,
        chain,
        ANY_VALUE(artemis_chain_id) as artemis_chain_id,
        ANY_VALUE(vm_type) as vm_type,
        MAX(seen_in_events) as seen_in_events,
        MAX(seen_in_txs) as seen_in_txs,
        MAX(seen_in_traces) as seen_in_traces,
        MIN(first_seen_at) as first_seen_at,
        MAX(last_seen_at) as last_seen_at
    FROM all_addresses
    GROUP BY 1, 2
)

SELECT
    ab.artemis_chain_id || ':' || ab.address as artemis_address_id,
    ab.address,
    ab.artemis_chain_id,
    ab.chain,
    ab.vm_type,

    {% if is_incremental() %}
    -- Source provenance: monotonic TRUE (once seen in a source, stays seen)
    (ab.seen_in_events OR COALESCE(existing.seen_in_events, FALSE)) as seen_in_events,
    (ab.seen_in_txs OR COALESCE(existing.seen_in_txs, FALSE)) as seen_in_txs,
    (ab.seen_in_traces OR COALESCE(existing.seen_in_traces, FALSE)) as seen_in_traces,

    -- Timestamps
    ab.first_seen_at,
    GREATEST(ab.last_seen_at, COALESCE(existing.last_seen_at, ab.last_seen_at)) as last_seen_at,
    {% else %}
    ab.seen_in_events,
    ab.seen_in_txs,
    ab.seen_in_traces,

    -- Timestamps
    ab.first_seen_at,
    ab.last_seen_at,
    {% endif %}

    -- Audit
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
FROM address_base ab
{% if is_incremental() %}
-- Join on clustering key columns (artemis_chain_id, address) for partition pruning
LEFT JOIN {{ this }} existing
    ON ab.artemis_chain_id = existing.artemis_chain_id AND ab.address = existing.address
{% endif %}
