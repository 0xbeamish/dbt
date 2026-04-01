{{
    config(
        materialized="table",
        snowflake_warehouse="CENTRIFUGE",
        database="centrifuge",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ai_agent_enabled", "production"]
    )
}}

WITH
tokenized_metrics AS (
        SELECT
            date
            , chain
            , sum(tokenized_market_cap) as tokenized_market_cap
            , sum(tokenized_market_cap_net_change) as tokenized_market_cap_net_change
        FROM {{ ref("fact_centrifuge_tokenized_metrics") }}
        group by 1, 2
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=[
            'tokenized_metrics'
        ], column_name='chain') }}
    )
SELECT
    date_spine.date     
    , 'centrifuge' AS artemis_id 
    , date_spine.chain
    -- Tokenized Metrics
    , tokenized_metrics.tokenized_market_cap
    , tokenized_metrics.tokenized_market_cap_net_change
FROM date_spine
LEFT JOIN tokenized_metrics using (date, chain)