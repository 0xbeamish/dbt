{{ config(materialized="table", tags=["algorand"]) }}

WITH 
    txns_and_fees AS (
        SELECT
            DATE(DATE_TRUNC(block_timestamp, DAY)) date
            , sum(block_tx_cnt) txns
            , sum(block_gas_sum_malgo)/pow(10,6) fees_native
        FROM {{ source("nodely_algorand", "blocks") }}
        GROUP BY date
    ),
    rewards AS (
        SELECT
            DATE(DATE_TRUNC(block_timestamp, DAY)) date
            , SUM(IF(from_addr_id = 90, value_float, 0)) rewards_algo 
        FROM {{ source("nodely_algorand", "transactions") }}
        GROUP BY date
    ), addr_activity AS (
        select 
            block_timestamp, addr_id
        from {{ source("nodely_algorand", "transactions") }} t
        INNER JOIN  UNNEST([
            from_addr_id,
            to_addr_id,
            clawback_from_addr_id,
            close_to_addr_id
            ]) as addr_id
    ),
    dau AS (
        select
            DATE(DATE_TRUNC(block_timestamp, DAY))  date
            , count(distinct(addr_id)) dau
        from addr_activity 
        group by date
    ), aggregates AS (
         select
            DATE(DATE_TRUNC(block_timestamp, DAY)) date
            ,count(distinct(case when not is_inner then addr_id else NULL end)) unique_eoas
            ,count(distinct(case when dir = 'outflow' then addr_id else NULL end)) unique_senders
            ,count(distinct(case when dir = 'inflow' then addr_id else NULL end)) unique_receivers
            ,countIf(dir = 'outflow' and transaction_type = 'acc_payment_create') new_eoas
            ,count(distinct(case when dir = 'inflow' then addr_id || ':' || other_addr_id else NULL end)) unique_pairs
            ,count(distinct(case when dir = 'outflow' and not is_inner then addr_id || ':' || other_addr_id else NULL end)) unique_eoa_pairs
            ,count(distinct(token_id)) unique_tokens
        from {{ source("nodely_algorand", "v_flows_simple")}}
        group by date
    )
SELECT
    txns_and_fees.date
    , txns_and_fees.txns
    , txns_and_fees.fees_native
    , rewards.rewards_algo
    , dau.dau
    , aggregates.unique_eoas
    , aggregates.unique_senders
    , aggregates.unique_receivers
    , aggregates.new_eoas
    , aggregates.unique_pairs
    , aggregates.unique_eoa_pairs
    , aggregates.unique_tokens
FROM txns_and_fees
LEFT JOIN rewards ON txns_and_fees.date = rewards.date
LEFT JOIN dau ON txns_and_fees.date = dau.date
LEFT JOIN aggregates ON txns_and_fees.date = aggregates.date
WHERE 
    txns_and_fees.date < current_date()
