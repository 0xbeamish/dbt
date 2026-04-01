{{
    config(
        materialized = 'table',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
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
        AND address NOT IN (
            '0x200000000000000000000000000000000000010c',
            '0x2000000000000000000000000000000000000168',
            '0x2000000000000000000000000000000000000123',
            '0x20000000000000000000000000000000000000eb',
            '0x20000000000000000000000000000000000000ef',
            '0x20000000000000000000000000000000000000f1'
        ) -- exclude USDT and USDH transferred off of hyperevm to hypercore
    GROUP BY 1, 2
)

, fundamentals AS (
    SELECT
        date
        , token
        , transfer_volume
        , stablecoin_dau
        , holder_dau
    FROM {{ ref('ez_hyperevm_fundamentals_by_token') }}
)

, date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'supply',
            'fundamentals'
        ],
        column_name='token'
    ) }}
)

SELECT
    date_spine.date
    , date_spine.token
    , supply.supply AS stablecoin_supply
    , fundamentals.transfer_volume AS stablecoin_transfer_volume
    , fundamentals.stablecoin_dau
    , fundamentals.holder_dau AS p2p_stablecoin_token_holder_count
FROM date_spine
LEFT JOIN supply
    ON date_spine.date = supply.date
    AND date_spine.token = supply.token
LEFT JOIN fundamentals
    ON date_spine.date = fundamentals.date
    AND date_spine.token = fundamentals.token
WHERE {{ filter_null_metrics(['supply', 'fundamentals']) }}