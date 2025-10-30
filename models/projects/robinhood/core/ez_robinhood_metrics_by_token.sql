{{
    config(
        materialized="table",
        snowflake_warehouse="ROBINHOOD",
        database="robinhood",
        schema="core",
        alias="ez_metrics_by_token",
        tags=["ez_metrics"],
    )
}}

WITH 
    mints_burns AS (
        SELECT
            date
            , token
            , SUM(net_shares_tokenized) AS net_shares_tokenized
            , SUM(tokenized_market_cap) AS tokenized_market_cap
            , SUM(tokenized_market_cap_net_change) AS tokenized_market_cap_net_change
            , SUM(mints_native - burns_native) AS net_shares_added
            , SUM((mints_native - burns_native) * price) AS net_tokenization  
        FROM {{ ref("fact_robinhood_mints_burns") }}
        GROUP BY 1, 2
    )
    , number_of_tokens AS (
        SELECT
            date
            , token
            , COUNT(DISTINCT token) AS num_of_tokens
        FROM {{ ref("fact_robinhood_mints_burns") }}
        WHERE net_shares_tokenized > 0
        GROUP BY 1, 2
    )
SELECT 
    mb.date -- Date spine is already in the mints_burns table
    , mb.token
    , mb.tokenized_market_cap
    , mb.tokenized_market_cap_net_change
    , mb.net_shares_tokenized
    , mb.net_shares_added
    , mb.net_tokenization
    , nt.num_of_tokens
FROM mints_burns mb
LEFT JOIN number_of_tokens nt USING (date, token)