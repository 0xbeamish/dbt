{{
    config(
        materialized="incremental"
        , snowflake_warehouse="MULTIVERSX"
        , database='RESULTS'
        , schema='EZ_METRICS'
        , alias="ez_metrics"
        , incremental_strategy="merge"
        , unique_key="date"
        , on_schema_change="append_new_columns"
        , merge_update_columns=var("backfill_columns", [])
        , merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none
        , full_refresh=var("full_refresh", false)
        , group="ez_metrics",
 tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    fundamental_data as (
        select
            date
            , txns
            , daa::number as dau
            , gas as fees_native
            , gas_usd as fees
            , case when txns > 0 then fees / txns end as avg_txn_fee
        from {{ ref("fact_multiversx_txns") }}
        left join {{ ref("fact_multiversx_daa") }} using (date)
        left join {{ ref("fact_multiversx_gas_gas_usd") }} using (date)
    )
    , github_data as ({{ get_github_metrics("elrond") }})
    , dex_volumes as ({{ get_defillama_metrics("multiversx") }})
    , tvl as ({{ get_defillama_metrics("elrond") }})
    , price_data as ({{ get_coingecko_metrics("elrond-erd-2") }})
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'fundamental_data',
                'github_data',
                'dex_volumes',
                'tvl',
                'price_data'
            ]
        ) }}
    )

select
    date_spine.date
    , 'multiversx' as artemis_id
    -- Standardized Metrics
    -- Market Data
    , price
    , market_cap
    , fdmc
    , token_volume
    -- Chain Metrics
    , f.txns as chain_txns
    , f.txns
    , f.dau as chain_dau
    , f.dau
    , f.avg_txn_fee as chain_avg_txn_fee
    , dfl.dex_volumes as chain_spot_volume
    , tvl.tvl

    -- Fees Metrics
    , f.fees
    , f.fees_native

    -- Developer Metrics
    , weekly_commits_core_ecosystem
    , weekly_commits_sub_ecosystem
    , weekly_developers_core_ecosystem
    , weekly_developers_sub_ecosystem

    -- Other Metrics
    , token_turnover_circulating
    , token_turnover_fdv
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_data f using (date)
left join github_data using (date)
left join dex_volumes dfl using (date)
left join tvl using (date)
left join price_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
