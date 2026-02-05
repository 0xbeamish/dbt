{{
    config(
        materialized="incremental"
        , snowflake_warehouse="EULER"
        , unique_key=["date", "contract_address"]
        )
}}

SELECT
    block_timestamp::date as date
    , contract_address
    , 'EUL' as token
    , sum(amount) as token_incentives
    , sum(amount_native) as token_incentives_native
FROM {{ ref('fact_ethereum_token_transfers') }}
WHERE contract_address = lower('0xd9fcd98c322942075a5c3860693e9f4f03aae07b')
AND from_address in (lower('0xf3e621395fc714B90dA337AA9108771597b4E696'))
{% if is_incremental() %}
    and block_timestamp >= (select dateadd(day, -3, max(date)) from {{ this }})
{% endif %}
GROUP BY 1, 2
