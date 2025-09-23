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
    fundamental_data AS (
        SELECT
            date
            , 'ethereum' as chain
            , txns
            , daa
            , fees_native
            , fees_usd
        FROM {{ ref("fact_centrifuge_fundamental_metrics") }}
    )
    , tokenized_metrics AS (
        SELECT
            date
            , chain
            , sum(tokenized_mcap) as tokenized_mcap
            , sum(tokenized_mcap_change) as tokenized_mcap_change
            , sum(token_holder_count) as token_holder_count
        FROM {{ ref("fact_centrifuge_tokenized_metrics") }}
        group by 1, 2
    )
SELECT
    date     
    , 'centrifuge' AS artemis_id 
    , chain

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

    -- Tokenized Metrics
    , tokenized_metrics.tokenized_mcap
    , tokenized_metrics.tokenized_mcap_change
    , tokenized_metrics.token_holder_count
FROM fundamental_data
full outer join tokenized_metrics USING(date, chain)