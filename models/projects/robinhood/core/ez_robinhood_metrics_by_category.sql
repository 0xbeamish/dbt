{{
    config(
        materialized="table",
        snowflake_warehouse="ROBINHOOD",
        database="robinhood",
        schema="core",
        alias="ez_metrics_by_category",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    mints_burns as (
        SELECT
            date
            , category
            , SUM(mints_native - burns_native) AS net_mints_native
            , SUM(net_shares_tokenized) AS net_shares_tokenized
            , SUM(tokenized_market_cap) AS tokenized_market_cap
            , SUM(tokenized_market_cap_net_change) AS tokenized_market_cap_net_change
            , SUM(mints_native - burns_native) AS net_shares_added
            , SUM((mints_native - burns_native) * price) AS net_tokenization
        FROM {{ ref("fact_robinhood_mints_burns") }}
        GROUP BY 1, 2
    )
    , number_of_tokens as (
        SELECT
            date
            , category
            , COUNT(DISTINCT token) AS num_of_tokens
        FROM {{ ref("fact_robinhood_mints_burns") }}
        WHERE net_shares_tokenized > 0
        GROUP BY 1, 2
    )
    , combined_data as (
        SELECT
            mb.date
            , mb.category
            , mb.tokenized_market_cap
            , mb.tokenized_market_cap_net_change
            , mb.net_shares_tokenized
            , mb.net_shares_added
            , mb.net_tokenization
            , nt.num_of_tokens
        FROM mints_burns mb
        LEFT JOIN number_of_tokens nt USING (date, category)
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=['combined_data'], column_name='category') }}
    )

select
    date_spine.date
    , date_spine.category
    , combined_data.tokenized_market_cap
    , combined_data.tokenized_market_cap_net_change
    , combined_data.net_shares_tokenized
    , combined_data.net_shares_added
    , combined_data.net_tokenization
    , combined_data.num_of_tokens
from date_spine
left join combined_data using (date, category)
