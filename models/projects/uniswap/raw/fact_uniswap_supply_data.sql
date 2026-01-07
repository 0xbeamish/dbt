{{
    config(
        materialized="table",
        snowflake_warehouse="UNISWAP_SM",
    )
}}

-- One time 100m UNI burn captured in treasury models
-- Recurring token burns from fee auctions captured in fact_uniswap_auction_burns
with daily_auction_burns as(
    select
        block_timestamp::date as date,
        sum(amount_native) as daily_auction_burns
    from {{ ref("fact_uniswap_auction_burns") }}
    group by 1
)
, uni_in_treasury as (
    SELECT
        date,
        sum(treasury_native) as treasury_native
    FROM {{ ref("fact_uniswap_treasury_by_token") }}
    WHERE token = 'UNI'
    GROUP BY 1
)

SELECT
    ds.date,
    0 as uncreated_tokens,
    treasury_native,
    coalesce(daily_auction_burns, 0) + case when ds.date = '2025-12-27' then 100e6 else 0 end as total_daily_burns, -- 100m UNI burn on 2025-12-27
    sum(total_daily_burns) over (order by ds.date) as cumulative_total_burns,
    ((400 * 1e6) - coalesce(v.total_insider_vested, 400e6)) as unvested_insider_tokens,

    1e9 as max_supply,
    1e9 - coalesce(cumulative_total_burns, 0) as total_supply,
    total_supply - coalesce(treasury_native, 0) as issued_supply,
    issued_supply - coalesce(unvested_insider_tokens, 0) as circulating_supply
FROM {{ ref("dim_date_spine") }} ds
LEFT JOIN uni_in_treasury USING(DATE)
LEFT JOIN {{ ref("fact_uniswap_insider_vesting") }} v USING(DATE)
LEFT JOIN daily_auction_burns USING(DATE)
WHERE ds.date between '2020-09-15' AND to_date(sysdate())
