-- Daily Holyheld card metrics broken down by chain.
-- Chains: ethereum, polygon, avalanche, optimism, arbitrum, base, bsc, sonic, solana.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="HOLYHELD",
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        incremental_strategy="merge",
        unique_key=["date", "chain"],
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with transfer_data as (
    -- Compute DAU directly from fact table to avoid double-counting users
    -- active across multiple tokens on the same chain in the same day
    select
        date,
        chain,
        count(distinct from_address) as dau,
        count(*) as txns,
        sum(transfer_volume) as transfer_volume
    from {{ ref("fact_holyheld_transfers") }}
    group by 1, 2
),

date_spine as (
    {{ custom_date_spine(ctes_list=['transfer_data'], column_name='chain') }}
)

select
    date_spine.date,
    date_spine.chain,
    transfer_data.dau,
    transfer_data.txns,
    transfer_data.transfer_volume,
    sysdate() as created_on,
    sysdate() as modified_on
from date_spine
left join transfer_data
    on date_spine.date = transfer_data.date
    and date_spine.chain = transfer_data.chain
where {{ filter_null_metrics(['transfer_data']) }}
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
