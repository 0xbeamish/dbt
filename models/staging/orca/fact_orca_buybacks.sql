{{
    config(
        materialized="incremental",
        unique_key="date",
        snowflake_warehouse="ORCA",
    )
}}

with prices as (
    {{get_coingecko_price_with_latest("orca")}}
)
SELECT
    block_timestamp::date as date,
    sum(amount) as buyback_native,
    sum(amount * p.price) as buyback
FROM
    {{ source("SOLANA_FLIPSIDE", "fact_transfers") }} t
LEFT JOIN prices p ON p.date= t.block_timestamp::date
WHERE
    mint = 'orcaEKTdK7LKz57vaAYr9QeNsVEPfiu6QeMU1kektZE'
    and tx_from = 'CRQd5wvbf6FKVmjHC7on8w4pzFPzudij2BKXRcMCu7aK'
    and tx_to = 'J4Y2ryHy32uiBNksCQ65Ati2euAUQWgd5UHU31oRtncS'
    {%if is_incremental() %}
        and block_timestamp::date >= (select dateadd(day, -2, max(date)) from {{ this }})
    {% endif %}
GROUP BY 1
