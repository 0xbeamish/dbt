{{
    config(
        materialized="incremental",
        snowflake_warehouse="APTOS",
        database="aptos",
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
        select
            date
            , chain
            , txns
            , daa as dau
            , gas as fees_native
            , gas_usd as fees
            , fees / txns as avg_txn_fee
            , revenue
            , gas as revenue_native
        from {{ ref("fact_aptos_daa_txns_gas_gas_usd_revenue") }}
    )
    , market_metrics as ({{ get_coingecko_metrics("aptos") }})
    , artemis_tvl as ({{ get_artemis_tvl_for_chain("aptos") }})
    , github_data as ({{ get_github_metrics("aptos") }})
    , rolling_metrics as ({{ get_rolling_active_address_metrics("aptos") }})
    , aptos_dex_volumes as (
        select
            date
            , coalesce(volume_usd, 0) as dex_volumes
        from {{ ref("fact_aptos_dex_volumes") }}
    )
    , storage_fees as (
        select
            date
            , storage_fee_refund
            , storage_fee_refund_native
        from {{ ref("fact_aptos_storage_fees") }}
    )
    , supply_metrics as (
        select
            date
            , total_supply_native
            , issued_supply_native AS outstanding_supply_native
            , circulating_supply_native
            , emissions_native as gross_emissions_native
        from {{ ref("fact_aptos_supply") }}
    )
    , date_spine as (
        select date
        from {{ ref("dim_date_spine") }}
        where date < to_date(sysdate())
            and date >= (select min(date) from aptos_dex_volumes)
    )
select
    date_spine.date
    , 'aptos' as artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Chain Metrics
    , fundamental_data.dau as chain_dau
    , fundamental_data.dau as dau
    , rolling_metrics.mau as chain_mau
    , rolling_metrics.mau as mau
    , rolling_metrics.wau as chain_wau
    , rolling_metrics.wau as wau
    , fundamental_data.txns as chain_txns
    , fundamental_data.txns as txns
    , fundamental_data.avg_txn_fee as chain_avg_txn_fee
    , aptos_dex_volumes.dex_volumes as chain_spot_volume
    , aptos_dex_volumes.dex_volumes as chain_spot_volume_adjusted -- Added for metric consistency across chains
    , artemis_tvl.chain_tvl as chain_tvl
    , artemis_tvl.chain_tvl as tvl

    -- Fee Data
    , fundamental_data.fees as chain_fees
    , fundamental_data.fees as fees
    , fundamental_data.fees as burned_fee_allocation

    -- Financial Metrics
    , fundamental_data.revenue  - storage_fees.storage_fee_refund as passive_revenue
    , fundamental_data.revenue  - storage_fees.storage_fee_refund as revenue
    , fundamental_data.revenue_native - storage_fees.storage_fee_refund_native as revenue_native

    -- Developer Metrics
    , github_data.weekly_commits_core_ecosystem
    , github_data.weekly_commits_sub_ecosystem
    , github_data.weekly_developers_core_ecosystem
    , github_data.weekly_developers_sub_ecosystem

    -- Supply Metrics
    , supply_metrics.total_supply_native
    , supply_metrics.outstanding_supply_native
    , supply_metrics.circulating_supply_native
    , supply_metrics.gross_emissions_native

    -- Turnover Metrics
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_data on date_spine.date = fundamental_data.date
left join market_metrics on date_spine.date = market_metrics.date
left join artemis_tvl on date_spine.date = artemis_tvl.date
left join github_data on date_spine.date = github_data.date
left join rolling_metrics on date_spine.date = rolling_metrics.date
left join aptos_dex_volumes on date_spine.date = aptos_dex_volumes.date
left join storage_fees on date_spine.date = storage_fees.date
left join supply_metrics on date_spine.date = supply_metrics.date
where true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
and date_spine.date < to_date(sysdate())
