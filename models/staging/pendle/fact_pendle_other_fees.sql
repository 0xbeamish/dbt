{{
    config(
        materialized="incremental",
        snowflake_warehouse="PENDLE",
        unique_key=['date', 'token']
    )
}}

SELECT
    block_timestamp::date as date,
    'ethereum' as chain,
    symbol as token,
    sum(amount_usd) as fees,
    sum(amount) as fees_native
FROM
    {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
WHERE
    lower(to_address) = lower('0x3942F7B55094250644cFfDa7160226Caa349A38E')
    {% if is_incremental() %}
        and block_timestamp::date >= (select dateadd(day, 3, max(date)) from {{ this }})
    {% endif %}
    and lower(contract_address) <> lower('0xdAC17F958D2ee523a2206206994597C13D831ec7')
GROUP BY 1, 3