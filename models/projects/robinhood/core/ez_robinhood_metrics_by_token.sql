{{
    config(
        materialized="table",
        snowflake_warehouse="ROBINHOOD",
        database="robinhood",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

WITH
    mints_burns AS (
        SELECT
            date
            , token
            , category
            , SUM(net_shares_tokenized) AS net_shares_tokenized
            , SUM(tokenized_market_cap) AS tokenized_market_cap
            , SUM(tokenized_market_cap_net_change) AS tokenized_market_cap_net_change
            , SUM(mints_native - burns_native) AS net_shares_added
            , SUM((mints_native - burns_native) * price) AS net_tokenization
        FROM {{ ref("fact_robinhood_mints_burns") }}
        GROUP BY 1, 2, 3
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
    , date_spine AS (
        {{ custom_date_spine(
            ctes_list=[
                'mints_burns',
                'number_of_tokens'
            ],
            column_name='token'
        ) }}
    )
SELECT
    date_spine.date
    , date_spine.token
    , mints_burns.category
    , mints_burns.tokenized_market_cap
    , mints_burns.tokenized_market_cap_net_change
    , mints_burns.net_shares_tokenized
    , mints_burns.net_shares_added
    , mints_burns.net_tokenization
    , number_of_tokens.num_of_tokens
FROM date_spine
LEFT JOIN mints_burns
    ON date_spine.date = mints_burns.date
    AND date_spine.token = mints_burns.token
LEFT JOIN number_of_tokens
    ON date_spine.date = number_of_tokens.date
    AND date_spine.token = number_of_tokens.token
WHERE {{ filter_null_metrics(['mints_burns', 'number_of_tokens']) }}
