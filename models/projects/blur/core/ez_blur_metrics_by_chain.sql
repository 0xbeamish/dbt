{{
    config(
        materialized = 'table',
        snowflake_warehouse = 'BLUR',
        database = 'blur',
        schema = 'core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias = 'ez_metrics_by_chain'
    )
}}


WITH
    date_spine AS (
        SELECT date, 'ethereum' as chain
        FROM {{ ref("dim_date_spine") }}
        WHERE date BETWEEN '2022-10-17' AND to_date(sysdate())
    )
    , blur_fees as (
        select *
        from {{ ref("fact_blur_fees") }}
    )
    , blur_daus as (
        select *
        from {{ ref("fact_blur_daus") }}
    )
    , blur_daily_txns as (
        select *
        from {{ ref("fact_blur_daily_txns") }}
    )

select
    ds.date
    , ds.chain

    -- Standardized Metrics

    -- Usage Metrics
    , blur_daus.dau as nft_dau
    , blur_daus.dau
    , blur_daily_txns.daily_txns as nft_txns
    , blur_daily_txns.daily_txns as txns

    -- Fee Metrics
    , blur_fees.fees as nft_fees
    , blur_fees.fees as fees
    , blur_fees.fees as service_fee_allocation

from date_spine ds 
left join blur_fees using (date, chain)
left join blur_daus using (date, chain)
left join blur_daily_txns using (date, chain)
where ds.date < to_date(sysdate())