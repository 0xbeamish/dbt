{{ config(
    materialized='view',
    database="CORE",
    schema="OBSERVABILITY",
    alias="evm_fact_table_observations_latest",
    tags=["observability"]
) }}

/*
LATEST EVM FACT TABLE OBSERVATIONS - Current state view

Purpose:
    Provides the most recent observation for each fact_type + chain combination.
    Use this view for dashboards, alerts, and current-state reporting.

Design:
    - Computed dynamically from the append-only observations table
    - No storage cost (it's a view)
    - Always reflects the latest snapshot

Example Queries:
    -- Current coverage across all chains and fact types
    SELECT * FROM {{ this }} ORDER BY chain, fact_type;
    
    -- Which chains are lagging? (last_block_timestamp > 1 hour ago)
    SELECT chain, fact_type, last_block_timestamp, 
           datediff('hour', last_block_timestamp, current_timestamp()) as hours_behind
    FROM {{ this }}
    WHERE last_block_timestamp < dateadd('hour', -1, current_timestamp())
    ORDER BY hours_behind DESC;
    
    -- Summary by chain
    SELECT chain, 
           count(*) as fact_table_count,
           sum(record_count) as total_records,
           min(first_block_timestamp) as earliest_data,
           max(last_block_timestamp) as latest_data
    FROM {{ this }}
    GROUP BY 1
    ORDER BY total_records DESC;
*/

with ranked as (
    select
        *,
        row_number() over (
            partition by fqn, artemis_chain_id 
            order by snapshot_ts desc
        ) as rn
    from {{ ref('int_evm_fact_table_observations') }}
)

select
    snapshot_ts,
    snapshot_date,
    vm_type,
    fact_type,
    fqn,
    artemis_chain_id,
    chain,
    chain_display_name,
    first_block_timestamp,
    last_block_timestamp,
    last_processed_at,
    record_count
from ranked
where rn = 1
