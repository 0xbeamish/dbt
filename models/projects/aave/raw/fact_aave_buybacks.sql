{{
    config(
        meta={"share_view_name": "fact_aave_buybacks"},
        post_hook="{{ set_share_view_name_comment() }}",
        materialized="incremental",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        unique_key="date",
    )
}}
SELECT
    block_timestamp::date as date
    , sum(amount) as buybacks
    , sum(amount_native) as buybacks_native
FROM
    {{ ref('fact_ethereum_token_transfers') }}
WHERE to_address in(
    lower('0x22740deBa78d5a0c24C58C740e3715ec29de1bFa') -- Aave Financial Committee (AFC) wallet
    , lower('0x464c71f6c2f760dda6093dcb91c24c39e5d6e18c') -- Treasury Collector wallet
    )
and contract_address = lower('0x7fc66500c84a76ad7e9c93437bfc5ac33e2ddae9') -- AAVE token
and block_timestamp::date >= '2025-04-09' -- Buybacks launched April 9th 2025
and from_address not in (
    lower('0x22740deBa78d5a0c24C58C740e3715ec29de1bFa') -- Exclude inter-treasury transfers (AFC wallet)
    , lower('0x464c71f6c2f760dda6093dcb91c24c39e5d6e18c') -- Exclude inter-treasury transfers (Treasury Collector)
)
{% if is_incremental() %}
    AND block_timestamp::date > (SELECT dateadd(day, -3, max(date)) FROM {{ this }})
{% endif %}
GROUP BY 1
