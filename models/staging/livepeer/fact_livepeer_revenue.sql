{{
    config(
        materialized="table",
        snowflake_warehouse="LIVEPEER",
    )
}}

with raw as (
    SELECT
        block_timestamp
        , 'arbitrum' as chain
        , decoded_log:faceValue::number / 1e18 as eth_amount
    FROM
        {{ ref('fact_arbitrum_decoded_events') }}
    WHERE
        contract_address = lower('0xa8bB618B1520E284046F3dFc448851A1Ff26e41B')
    AND event_name = 'WinningTicketRedeemed'
    UNION ALL
    SELECT
        block_timestamp
        , 'ethereum' as chain
        , decoded_log:faceValue::number / 1e18 as eth_amount
    FROM
        {{ ref('fact_ethereum_decoded_events') }}
    WHERE
        contract_address = lower('0x5b1ce829384eebfa30286f12d1e7a695ca45f5d2')
    AND event_name = 'WinningTicketRedeemed'
)
, prices as (
    {{ get_coingecko_price_with_latest('ethereum') }}
)
SELECT
    block_timestamp::date as date,
    chain,
    sum(eth_amount) as fees_native,
    sum(eth_amount * p.price) as fees
FROM raw
LEFT JOIN prices p on p.date = raw.block_timestamp::date
GROUP BY 1, 2
