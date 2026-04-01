{{
    config(
        materialized="table",
        database = 'RESERVE',
        schema = 'core',
        snowflake_warehouse = 'RESERVE',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias = 'ez_metrics_by_chain'
    )
}}

with reserve_data as (
    select
        date
        , dau
        , tvl
        , revenue
        , rtokens_mc
    from {{ ref("ez_reserve_metrics") }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['reserve_data']) }}
)

select
    date_spine.date
    , 'reserve' as artemis_id
    , 'ethereum' as chain

    -- Standardized Metrics

    -- Usage Data
    , reserve_data.dau
    , reserve_data.tvl

    -- Financial Statements
    , reserve_data.revenue

    -- Bespoke Metrics
    , reserve_data.rtokens_mc

from date_spine
left join reserve_data using (date)