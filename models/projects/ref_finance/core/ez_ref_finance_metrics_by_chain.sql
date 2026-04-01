{{
    config(
        materialized = 'view',
        snowflake_warehouse = 'REF_FINANCE',
        unique_key = ['date'],
        alias = 'ez_metrics_by_chain',
        schema = 'core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        database = 'REF_FINANCE'
    )
}}

with ref_finance_data as (
    select
        date
        , price
        , market_cap
        , fdmc
        , token_volume
        , spot_dau
        , spot_txns
        , spot_volume
        , token_turnover_circulating
        , token_turnover_fdv
    from {{ref('ez_ref_finance_metrics')}}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['ref_finance_data']) }}
)

select
    date_spine.date
    , 'ref_finance' as artemis_id
    , 'near' as chain
    -- Standardized Metrics

    -- Market Metrics
    , ref_finance_data.price
    , ref_finance_data.market_cap
    , ref_finance_data.fdmc
    , ref_finance_data.token_volume

    -- Usage Metrics
    , ref_finance_data.spot_dau
    , ref_finance_data.spot_txns
    , ref_finance_data.spot_volume

    -- Other Metrics
    , ref_finance_data.token_turnover_circulating
    , ref_finance_data.token_turnover_fdv
from date_spine
left join ref_finance_data using (date)
