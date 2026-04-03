{{ config(
    materialized="incremental",
    snowflake_warehouse="USDT0",
    database="USDT0",
    schema="core",
    alias="ez_metrics",
    incremental_strategy="merge",
    unique_key="date",
    on_schema_change="append_new_columns",
    merge_update_columns=var("backfill_columns", []),
    merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
    full_refresh=false,
    group="ez_metrics",
    tags=["ez_metrics", "ai_agent_enabled", "production"]
) }}

{% set backfill_date = var("backfill_date", None) %}

with raw_data as (
    select
        src_block_timestamp::date as date,
        count(distinct src_address) as bridge_dau,
        count(*) as bridge_txns,
        sum(amount_sent) as bridge_volume,
    from {{ ref("fact_usdt0_transfers") }}
    group by date
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
            'raw_data'
        ]
    ) }}
)
select
    date_spine.date,
    'usdt0' as app,
    'Bridge' as category,
    bridge_dau,
    bridge_txns,
    bridge_volume,
    -- timestamp columns
    sysdate() as created_on,
    sysdate() as modified_on
from date_spine
left join raw_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
