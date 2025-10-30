{{
    config(
        materialized = 'incremental',
        database = 'robinhood',
        schema = 'core',
        snowflake_warehouse = 'ROBINHOOD',
        alias = 'ez_metrics',
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH 
    mints_burns AS (
        SELECT
            date
            , SUM(net_shares_tokenized) AS net_shares_tokenized
            , SUM(tokenized_market_cap) AS tokenized_market_cap
            , SUM(tokenized_market_cap_net_change) AS tokenized_market_cap_net_change
            , SUM(mints_native - burns_native) AS net_shares_added
            , SUM((mints_native - burns_native) * price) AS net_tokenization  
        FROM {{ ref("fact_robinhood_mints_burns") }}
        GROUP BY 1
    )
    , number_of_tokens AS (
        SELECT
            date
            , COUNT(DISTINCT token) AS num_of_tokens
        FROM {{ ref("fact_robinhood_mints_burns") }}
        WHERE net_shares_tokenized > 0
        GROUP BY 1
    )
SELECT 
    mb.date -- Date spine is already in the mints_burns table
    , 'robinhood' as artemis_id
    , mb.net_shares_tokenized
    , mb.tokenized_market_cap
    , mb.tokenized_market_cap_net_change
    , nt.num_of_tokens
    , mb.net_shares_added
    , mb.net_tokenization
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM mints_burns mb
LEFT JOIN number_of_tokens nt ON mb.date = nt.date
WHERE true
{{ ez_metrics_incremental('mb.date', backfill_date) }}
AND mb.date < TO_DATE(SYSDATE())