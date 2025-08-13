{{
    config(
        materialized="table",
        snowflake_warehouse="OKB",
    )
}}

with date_spine as (
    select date from {{ ref("dim_date_spine") }}
    WHERE date between '2019-01-01' and to_date(sysdate())
)
, base as (
    SELECT
        block_timestamp::date as date
        , sum(coalesce(amount_usd,0)) as buyback
        , sum(coalesce(amount,0)) as buyback_native 
    FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }} t
    WHERE lower(t.contract_address) = lower('0x75231F58b43240C9718Dd58B4967c5114342a86c')
    and lower(t.to_address) = lower('0xFf1Ee8604F9ec9C3bB292633bB939321AE861B30')
    group by 1
)
, sparse as (
    SELECT
        ds.date,
        coalesce(base.buyback, 0) as buyback,
        coalesce(base.buyback_native, 0) as buyback_native
    FROM date_spine ds
    LEFT JOIN base using (date)
)
SELECT
    date,
    buyback,
    buyback_native,
    sum(buyback_native) over (order by date) as cumulative_buyback_native
FROM sparse