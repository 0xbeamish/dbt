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
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2022-03-12'
          AND date < to_date(sysdate())
    )
    , fundamental_data AS (
        SELECT
            date
            , txns
            , daa
            , fees_native
            , fees_usd
        FROM {{ ref("fact_centrifuge_fundamental_metrics") }}
    )
SELECT
    date_spine.date     
    , 'centrifuge' AS artemis_id 
    , 'ethereum' AS chain

    -- Usage Data
    , fundamental_data.daa AS chain_dau
    , fundamental_data.daa AS dau
    , fundamental_data.txns AS chain_txns
    , fundamental_data.txns AS txns

    -- Fee Data
    , fundamental_data.fees_native
    , fundamental_data.fees_usd AS fees 
    , fundamental_data.fees_usd / fundamental_data.txns AS chain_avg_txn_fee
    , fundamental_data.fees_usd AS l1_fee_allocation
FROM date_spine
LEFT JOIN fundamental_data USING(date)
