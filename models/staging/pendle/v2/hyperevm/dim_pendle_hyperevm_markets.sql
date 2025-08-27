{{
    config(
        materialized="incremental",
        snowflake_warehouse="PENDLE",
        unique_key = "market_address"
    )
}}

SELECT
    DECODED_LOG:market::STRING as market_address,
    DECODED_LOG:PT::STRING as pt_address,
    NULL as sy_address, -- Hardcoding because no access to HyperEVM traces, which is why we can't use the macro
    block_timestamp,
FROM
    {{ ref('fact_hyperevm_decoded_events') }}
WHERE
    event_name = 'CreateNewMarket'
    {% if is_incremental() %}
        AND block_timestamp > dateadd(day, -3, to_date(sysdate()))
    {% else %}
        AND block_timestamp > '2022-11-22'
    {% endif %}
    