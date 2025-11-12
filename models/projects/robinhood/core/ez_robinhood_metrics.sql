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
    , equities_data as (
        select
            date
            , aum
            , earnings
            , revenue
            , volume
        from {{ ref("fact_robinhood_equities_data") }}
    )
    , date_spine as (
        select date
        from {{ ref("dim_date_spine") }}
        where date between (select min(date) from equities_data) and to_date(sysdate())
    )
SELECT 
    ds.date
    , 'robinhood' as artemis_id
    , mb.net_shares_tokenized
    , mb.tokenized_market_cap
    , mb.tokenized_market_cap_net_change
    , nt.num_of_tokens
    , mb.net_shares_added
    , mb.net_tokenization

    -- Equities Data
    , ed.aum as auc
    , ed.earnings
    , ed.revenue
    , ed.volume
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine ds
left join mints_burns mb using (date)
left join number_of_tokens nt using (date)
left join equities_data ed using (date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())