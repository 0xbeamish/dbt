{{
    config(
        materialized="incremental",
        snowflake_warehouse="INK",
        database="ink",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    fundamental_data as (
        select * from {{ ref("fact_ink_fundamental_metrics") }}
    ),
    ink_dex_volumes as (
        select date, daily_volume as dex_volumes, daily_volume_adjusted as adjusted_dex_volumes
        from {{ ref("fact_ink_daily_dex_volumes") }}
    ),
    date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'fundamental_data',
                'ink_dex_volumes'
            ]
        ) }}
    )
    , chain_tvl as (
        {{ get_artemis_tvl_for_chain("ink") }}
    )
select
    date_spine.date
    , 'ink' as artemis_id

    -- Usage Data
    , fundamental_data.daa as chain_dau
    , fundamental_data.daa as dau
    , fundamental_data.txns as chain_txns
    , fundamental_data.txns as txns
    , ink_dex_volumes.dex_volumes as chain_spot_volume
    , ink_dex_volumes.adjusted_dex_volumes as adjusted_dex_volumes
    , chain_tvl.chain_tvl
    , chain_tvl.chain_tvl as tvl -- keeping for backwards compatibility

    -- Cashflow Metrics
    , fundamental_data.fees_native as fees_native
    , fundamental_data.fees as fees

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_data using (date)
left join ink_dex_volumes using (date)
left join chain_tvl using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())