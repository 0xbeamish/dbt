{{
    config(
        materialized = "incremental",
        snowflake_warehouse = "METIS",
        database = "RESULTS",
        schema = "EZ_METRICS",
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

with fees as (
    select
        date,
        fees_usd
    from {{ref("fact_metis_fees")}}
),
txns as (
    select
        date,
        txns
    from {{ref("fact_metis_txns")}}
)
, daus as (
    select
        date,
        dau
    from {{ref("fact_metis_dau")}}
)
, defillama_data as (
    {{ get_defillama_metrics("metis") }}
)
, supply_data as (
    select
        date
        , premine_unlocks_native
        , net_supply_change_native
        , circulating_supply_native
    from {{ref("fact_metis_supply_data")}}
)
, market_data as ({{ get_coingecko_metrics("metis-token") }})
, date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'fees',
            'txns',
            'daus',
            'defillama_data',
            'supply_data',
            'market_data'
        ]
    ) }}
)

select
    date_spine.date
    -- Standardized Metrics
    -- Market Data Metrics
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume
    -- Usage Metrics
    , daus.dau as chain_dau
    , daus.dau
    , txns.txns as chain_txns
    , txns.txns
    , defillama_data.dex_volumes as chain_spot_volume
    , defillama_data.tvl as tvl

    -- Fee Metrics
    , fees.fees_usd as chain_fees
    , fees.fees_usd as fees
    , fees.fees_usd * 0.7 as validator_fee_allocation
    , fees.fees_usd * 0.3 as other_fee_allocation

    -- Supply Metrics
    , supply_data.premine_unlocks_native
    , supply_data.net_supply_change_native
    , supply_data.circulating_supply_native

    -- Other Metrics
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- Timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fees using (date)
left join txns using (date)
left join daus using (date)
left join market_data using (date)
left join defillama_data using (date)
left join supply_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
