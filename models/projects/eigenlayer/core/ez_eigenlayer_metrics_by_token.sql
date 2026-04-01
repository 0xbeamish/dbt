{{
    config(
        materialized="table",
        snowflake_warehouse="EIGENLAYER",
        database="EIGENLAYER",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

-- Simplified ez metrics table that presents data by token from the fact table
with eigenlayer_restaked as (
    SELECT 
        date
        , chain
        , category
        , restaking_type
        , token_symbol
        , num_restaked_tokens as tvl_native
        , amount_restaked_usd as tvl
    FROM {{ref('fact_eigenlayer_restaked_assets')}}
)
, date_spine AS (
    {{ custom_date_spine(ctes_list=['eigenlayer_restaked'], column_name='token_symbol') }}
)

SELECT 
    date_spine.date
    , 'eigenlayer' as artemis_id
    , eigenlayer_restaked.chain
    , eigenlayer_restaked.category
    , eigenlayer_restaked.restaking_type
    , date_spine.token_symbol

    -- Usage Metrics
    , eigenlayer_restaked.tvl_native
    , eigenlayer_restaked.tvl
FROM date_spine
LEFT JOIN eigenlayer_restaked
    ON date_spine.date = eigenlayer_restaked.date
    AND date_spine.token_symbol = eigenlayer_restaked.token_symbol
WHERE {{ filter_null_metrics(['eigenlayer_restaked']) }}
ORDER BY date_spine.date, date_spine.token_symbol
