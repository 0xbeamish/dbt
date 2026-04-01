{{
    config(
        materialized="incremental",
        snowflake_warehouse="BERACHAIN",
        database="berachain",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    price_data as ({{ get_coingecko_metrics('berachain-bera') }}),
    dex_volumes as (
        select date, daily_volume as dex_volumes, daily_volume_adjusted as adjusted_dex_volumes
        from {{ ref("fact_berachain_daily_dex_volumes") }}
    ),
    supply_data as (
        select
            date
            , premine_unlocks_native
            , emission_native
            , burns_native
            , net_supply_change_native
            , circulating_supply_native
        from {{ ref('fact_berachain_supply_data') }}
    ),
    fundamental_metrics as (
        select * from {{ ref("fact_berachain_fundamental_metrics") }}
    ),
    date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'price_data',
                'dex_volumes',
                'supply_data',
                'fundamental_metrics'
            ]
        ) }}
    )
select
    date_spine.date
    , 'berachain' as artemis_id

    --Market Data
    , price_data.price
    , price_data.market_cap as market_cap
    , price_data.fdmc
    , price_data.token_volume

    --Usage Data
    , fundamental_metrics.daa as chain_dau
    , fundamental_metrics.daa as dau
    , fundamental_metrics.txns as chain_txns
    , fundamental_metrics.txns
    , dex_volumes.dex_volumes as chain_spot_volume
    , dex_volumes.adjusted_dex_volumes as adjusted_chain_spot_volume

    --Fee Data
    , fundamental_metrics.fees_native
    , fundamental_metrics.fees

    --Fee Allocation
    , supply_data.burns_native as burned_fee_allocation_native

    --Financial Statements
    , supply_data.burns_native * price_data.price as passive_revenue
    , supply_data.burns_native * price_data.price as revenue
    , supply_data.burns_native as revenue_native

    --Supply Data
    , supply_data.premine_unlocks_native
    , supply_data.emission_native as gross_emissions_native
    , supply_data.circulating_supply_native

    --TOKEN TURNOVER/OTHER DATA
    , price_data.token_turnover_circulating
    , price_data.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on

from date_spine
left join price_data using (date)
left join dex_volumes using (date)
left join supply_data using (date)
left join fundamental_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())