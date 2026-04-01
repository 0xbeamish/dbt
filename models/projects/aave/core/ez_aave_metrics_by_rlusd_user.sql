{{
    config(
        materialized="view",
        snowflake_warehouse="AAVE",
        database="aave",
        schema="core",
        alias="ez_metrics_by_rlusd_user",
        group="ez_metrics",
        tags=["ez_metrics", "production"],
    )
}}

select
    b.date
    , b.pool
    , b.user_address
    , b.balance_raw
    , b.balance as balance_native
    , b.balance * coalesce(p.shifted_token_price_usd, 1) as balance_usd
from {{ ref('fact_aave_rlusd_user_balances_daily') }} b
left join {{ ref('fact_coingecko_token_date_adjusted_gold') }} p
    on b.date = p.date
    and p.coingecko_id = 'ripple-usd'
