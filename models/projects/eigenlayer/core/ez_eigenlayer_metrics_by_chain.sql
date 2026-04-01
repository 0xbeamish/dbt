{{
    config(
        materialized="table",
        snowflake_warehouse="EIGENLAYER",
        database="EIGENLAYER",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

-- Simplified ez metrics table that aggregates data by chain from the fact table
WITH chain_aggregates AS (
    SELECT 
        date
        , chain
        , protocol
        , category
        , SUM(num_restaked_eth) AS num_restaked_eth
        , SUM(amount_restaked_usd) AS amount_restaked_usd
    FROM {{ref('fact_eigenlayer_restaked_assets')}}
    GROUP BY date, chain, protocol, category
)
, avs_rewards_submitted AS (
    SELECT 
        date
        , SUM(amount_usd) AS avs_rewards_submitted
    FROM {{ ref('fact_eigenlayer_avs_rewards_submitted') }}
    WHERE event_name ilike '%AVS%'
    GROUP BY date
)
, avs_rewards_claimed AS (
    SELECT 
        date
        , SUM(amount_usd) AS avs_rewards_claimed
    FROM {{ ref('fact_eigenlayer_avs_rewards_claimed') }}
    GROUP BY date
)
, avs_and_operator_counts AS (
    SELECT
        date
        , SUM(active_operators) AS active_operators
        , SUM(active_avs) AS active_avs
    FROM {{ ref('fact_eigenlayer_avs_and_operator_counts') }}
    GROUP BY date
)
, token_incentives as (
    SELECT
        date
        , SUM(amount_aduj) AS token_incentives_native
        , SUM(amount_usd) AS token_incentives
    FROM {{ ref('fact_eigenlayer_avs_rewards_submitted') }}
    WHERE event_name not ilike '%AVS%'
    GROUP BY date
)
, market_metrics as (
    {{get_coingecko_metrics('eigenlayer')}}
)
, date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'chain_aggregates',
            'avs_rewards_submitted',
            'avs_rewards_claimed',
            'avs_and_operator_counts',
            'token_incentives',
            'market_metrics'
        ]
    ) }}
)

SELECT
    date_spine.date
    , 'eigenlayer' as artemis_id
    , chain

    -- Standardized Metrics
    -- Market Metrics
    , market_metrics.price as price
    , market_metrics.token_volume as token_volume
    , market_metrics.market_cap as market_cap
    , market_metrics.fdmc as fdmc

    -- Usage Metrics
    , avs_rewards_submitted.avs_rewards_submitted as avs_rewards_submitted
    , avs_rewards_claimed.avs_rewards_claimed as avs_rewards_claimed
    , coalesce(avs_and_operator_counts.active_operators, 0) as active_operators
    , coalesce(avs_and_operator_counts.active_avs, 0) as active_avs
    , num_restaked_eth as tvl_native
    , amount_restaked_usd as tvl

    -- Financial Metrics
    , token_incentives.token_incentives as token_incentives
    , token_incentives.token_incentives_native as token_incentives_native
FROM date_spine
LEFT JOIN chain_aggregates using (date)
LEFT JOIN avs_rewards_submitted using (date)
LEFT JOIN avs_rewards_claimed using (date)
LEFT JOIN avs_and_operator_counts using (date)
LEFT JOIN token_incentives using (date)
LEFT JOIN market_metrics using (date)

ORDER BY date_spine.date