{{
    config(
        materialized="incremental",
        snowflake_warehouse="COSMOSHUB",
        database="cosmoshub",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    fundamental_data as (
        select
            date,
            sum(txns) as txns,
            sum(daa) as dau,
            sum(gas_usd) as fees,
            sum(revenue) as revenue,
            sum(wau) as wau,
            sum(mau) as mau,
            'cosmoshub' as chain
        from
            (
                {{
                    dbt_utils.union_relations(
                        relations=[
                            ref("fact_cosmoshub_daa"),
                            ref("fact_cosmoshub_txns"),
                            ref("fact_cosmoshub_fees_and_revenue"),
                            ref("fact_cosmoshub_rolling_active_addresses"),
                        ]
                    )
                }}
            )
        group by 1
    )
    , supply_data as (
        select
            date
            , max_supply_native
            , total_supply_native
            , outstanding_supply_native
            , circulating_supply_native
        from {{ ref("fact_cosmoshub_supply_data") }}
    )
    , date_spine as (
        select date from {{ ref("dim_date_spine") }}
        WHERE date between (select min(date) from supply_data) and to_date(sysdate())
    )
    , market_data as ({{ get_coingecko_metrics("cosmos") }})
    , defillama_data as ({{ get_defillama_metrics("cosmos") }})
    , github_data as ({{ get_github_metrics("cosmos") }})
select
    date_spine.date
    , 'cosmoshub' as artemis_id
    -- Standardized Metrics
    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Chain Metrics
    , f.txns as chain_txns
    , f.txns
    , f.dau as chain_dau
    , f.dau
    , f.wau as chain_wau
    , f.mau as chain_mau
    , f.fees / f.txns as chain_avg_txn_fee

    -- Fee Metrics
    , f.fees as chain_fees
    , f.fees as fees
    , f.revenue as treasury_fee_allocation
    , f.fees * 0.98 as validator_fee_allocation
    

    -- Financial Metrics
    , f.fees as revenue
    , f.revenue as passive_revenue

    -- Crypto Metrics
    , defillama_data.tvl
    -- Developer Metrics
    , github_data.weekly_commits_core_ecosystem
    , github_data.weekly_commits_sub_ecosystem
    , github_data.weekly_developers_core_ecosystem
    , github_data.weekly_developers_sub_ecosystem

    -- Supply Metrics
    , supply_data.max_supply_native
    , supply_data.total_supply_native
    , supply_data.outstanding_supply_native
    , supply_data.circulating_supply_native

    -- Other Metrics
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_data f on date_spine.date = f.date
left join market_data on date_spine.date = market_data.date
left join defillama_data on date_spine.date = defillama_data.date
left join github_data on date_spine.date = github_data.date
left join supply_data on date_spine.date = supply_data.date
where true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
and date_spine.date < to_date(sysdate())
