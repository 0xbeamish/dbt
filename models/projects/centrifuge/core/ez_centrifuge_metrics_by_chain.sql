{{
    config(
        materialized="table",
        snowflake_warehouse="CENTRIFUGE",
        database="centrifuge",
        schema="core",
        alias="ez_metrics_by_chain",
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
SELECT
    date     
    , 'centrifuge' AS artemis_id 
    , chain
    -- Tokenized Metrics
    , tokenized_metrics.tokenized_market_cap
    , tokenized_metrics.tokenized_market_cap_net_change
FROM tokenized_metrics