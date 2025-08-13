{{
    config(
        materialized="table",
        snowflake_warehouse="DIMO",
    )
}}

SELECT
    block_timestamp::date as date,
    SUM(amount) AS fees_native,
    SUM(amount_usd) AS fees
FROM
    {{ source("POLYGON_FLIPSIDE", "ez_token_transfers") }}
WHERE
    to_address = lower('0x62b98e019e0d3e4A1Ad8C786202e09017Bd995e1') 
    AND contract_address = lower('0xe261d618a959afffd53168cd07d12e37b26761db')
GROUP BY
    1