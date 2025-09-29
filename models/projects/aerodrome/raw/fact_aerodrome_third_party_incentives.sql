{{ 
    config(
        materialized='incremental',
        snowflake_warehouse='AERODROME',
        database='aerodrome',
        schema='raw',
        alias='fact_aerodrome_third_party_incentives',
        incremental_strategy='merge',
        unique_key=['date', 'tx_hash', 'event_index'],
    )
}}

-- This is a model abstracting bribes for Aerodrome.
-- Bribes are third_party_incentives that are paid to veAERO holders to incentivize them to vote to allocate
-- emissions to the third party protocol's token pools and drive liquidity for their token.

WITH claim_rewards_events AS (
    SELECT 
        DATE(block_timestamp) AS date
        , DATE_TRUNC(HOUR, block_timestamp) AS hour
        , block_timestamp
        , tx_hash 
        , event_index
        , decoded_log:"amount"::INT AS amount
        , decoded_log:"from"::VARCHAR AS from_address
        , decoded_log:"reward"::VARCHAR AS reward_token
    FROM {{ source('BASE_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE 1=1
        AND topic_0 = '0x9aa05b3d70a9e3e2f004f039648839560576334fb45c81f91b6db03ad9e2efc9' -- this is the topic0 for the ClaimRewards event
        AND origin_function_signature = '0x7715ee75' -- this is the function call signature for the Claim Bribes function
        {% if is_incremental() %}
            AND block_timestamp > (SELECT MAX(this.block_timestamp) FROM {{ this }} as this)
        {% endif %}
)

-- for some of these community launch tokens they are so new that coingecko or flipside does not have reliable price data
-- in these instances I am using the average hourly swap prices to derive price and using this where available
, community_launch_token_prices AS (
    WITH averaged_price AS (
        SELECT 
            DATE_TRUNC(HOUR, block_time) AS hour
            , CASE 
                WHEN token_bought_symbol IN (SELECT symbol FROM {{ ref('fact_aerodrome_community_launch_tokens')}}) THEN token_bought_symbol
                WHEN token_sold_symbol IN (SELECT symbol FROM {{ ref('fact_aerodrome_community_launch_tokens')}}) THEN token_sold_symbol
            END AS symbol
            , CASE 
                WHEN token_bought_symbol IN (SELECT symbol FROM {{ ref('fact_aerodrome_community_launch_tokens')}}) THEN token_bought_amount
                WHEN token_sold_symbol IN (SELECT symbol FROM {{ ref('fact_aerodrome_community_launch_tokens')}}) THEN token_sold_amount
            END AS amount
            , CASE 
                WHEN token_bought_address_hex IN (SELECT contract_address FROM {{ ref('fact_aerodrome_community_launch_tokens')}}) THEN token_bought_address_hex
                WHEN token_sold_address_hex IN (SELECT contract_address FROM {{ ref('fact_aerodrome_community_launch_tokens')}}) THEN token_sold_address_hex
            END AS contract_address
            , amount_usd / amount AS price_usd
        FROM {{ source('DUNE_DEX_VOLUMES', 'trades') }}
        WHERE 1=1
            {% if is_incremental() %}
                AND block_time > (SELECT MAX(this.block_timestamp) FROM {{ this }} as this)
            {% endif %}
            AND blockchain = 'base'
            AND project = 'aerodrome'
            AND (token_bought_symbol IN (SELECT symbol FROM {{ ref('fact_aerodrome_community_launch_tokens')}}) OR token_sold_symbol IN (SELECT symbol FROM {{ ref('fact_aerodrome_community_launch_tokens')}}))
    )

    SELECT 
        hour
        , symbol
        , contract_address
        , AVG(price_usd) AS price
    FROM averaged_price
    GROUP BY 1, 2, 3
    ORDER BY 1  ASC
)

SELECT 
    cre.date
    , cre.hour
    , cre.block_timestamp
    , cre.tx_hash
    , cre.event_index
    , cre.amount
    , cre.from_address
    , cre.reward_token
    , p.symbol
    , CASE WHEN cre.reward_token IN (SELECT clt.contract_address FROM {{ ref('fact_aerodrome_community_launch_tokens')}} clt) THEN 'community_launch' ELSE 'bribes' END AS incentive_type
    , (cre.amount / POW(10, COALESCE(clt.decimals, p.decimals))) * COALESCE(cl.price, p.price) AS amount_usd
FROM claim_rewards_events cre
LEFT JOIN {{ source('BASE_FLIPSIDE_PRICE', 'ez_prices_hourly') }} p
    ON cre.hour = p.hour
    AND LOWER(cre.reward_token) = LOWER(p.token_address)
LEFT JOIN community_launch_token_prices cl
    ON LOWER(cre.reward_token) = LOWER(cl.contract_address)
    AND cre.hour = cl.hour
LEFT JOIN {{ ref('fact_aerodrome_community_launch_tokens')}} clt 
    ON LOWER(cre.reward_token) = LOWER(clt.contract_address)