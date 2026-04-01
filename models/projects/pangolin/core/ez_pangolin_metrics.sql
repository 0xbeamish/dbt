{{
    config(
        materialized="incremental",
        snowflake_warehouse="PANGOLIN",
        database="pangolin",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key=["date"],
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        on_schema_change="append_new_columns",
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

-- Pangolin protocol-level metrics
-- Aggregates TVL, trading volume, fees, and DAU across all pools

{% set backfill_date = var("backfill_date", None) %}

with
    dex_swaps as (
        select
            to_date(block_timestamp) as date,
            count(distinct sender) as spot_dau,
            count(distinct sender) as dau,
            count(*) as spot_txns,
            count(*) as txns,
            sum(trading_volume) as spot_volume,
            sum(trading_fees) as spot_fees,
            sum(trading_fees) as fees,
            sum(gas_cost_native) as gas_cost_native,
            sum(gas_cost_native) as gas_cost
        from {{ ref("fact_pangolin_avalanche_dex_swaps") }}
        {% if is_incremental() %}
            where to_date(block_timestamp) >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
        group by 1
    ),

    tvl as (
        select
            date,
            sum(tvl) as tvl
        from {{ ref("fact_pangolin_avalanche_tvl_by_pool") }}
        {% if is_incremental() %}
            where date >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
        group by 1
    ),

    market_data as ({{ get_coingecko_metrics("pangolin") }}),

    date_spine as (
        {{
            custom_date_spine(
                ctes_list=["dex_swaps", "tvl", "market_data"]
            )
        }}
    )

select
    date_spine.date,
    'pangolin' as artemis_id,
    -- Market Data
    market_data.price,
    market_data.market_cap,
    market_data.fdmc,
    market_data.token_volume,
    market_data.token_turnover_circulating,
    market_data.token_turnover_fdv,
    -- Usage Metrics
    dex_swaps.spot_dau,
    dex_swaps.dau,
    dex_swaps.spot_txns,
    dex_swaps.txns,
    dex_swaps.spot_volume,
    tvl.tvl,
    -- Fees
    dex_swaps.spot_fees,
    dex_swaps.fees,

    -- Gas
    dex_swaps.gas_cost_native,
    dex_swaps.gas_cost,
    -- Metadata
    to_timestamp(sysdate()) as created_on,
    to_timestamp(sysdate()) as modified_on
from date_spine
left join dex_swaps using (date)
left join tvl using (date)
left join market_data using (date)
where true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
and date_spine.date < to_date(sysdate())
