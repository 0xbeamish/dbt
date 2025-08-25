{{
    config(
        materialized = 'table',
        tags=["ez_metrics"],
        database="hyperevm",
        schema="core",
        alias="ez_metrics_by_token",
        snowflake_warehouse="STABLECOIN_V2_LG_2",

    )
}}

WITH supply AS (
    SELECT 
        date 
        , symbol AS token
        , SUM(stablecoin_supply) AS supply
    FROM {{ ref('ez_hyperevm_stablecoin_metrics_by_address_with_labels') }}
    WHERE 1=1
        AND address != '0x200000000000000000000000000000000000010c' -- exclude USDT transferred off of hyperevm to hypercore
    GROUP BY 1, 2
)

, fundamentals AS (
    SELECT 
        date 
        , token 
        , transfer_volume
        , daily_active_addresses
        , holder_dau
    FROM {{ ref('ez_hyperevm_fundamentals_by_token') }}
)

SELECT 
    supply.date 
    , supply.token 
    , supply.supply AS stablecoin_supply
    , fundamentals.transfer_volume AS stablecoin_transfer_volume
    , fundamentals.daily_active_addresses AS stablecoin_dau
    , fundamentals.holder_dau AS p2p_stablecoin_token_holder_count
FROM supply
LEFT JOIN fundamentals
    ON supply.date = fundamentals.date
    AND supply.token = fundamentals.token
WHERE true
and supply.date < to_date(sysdate())