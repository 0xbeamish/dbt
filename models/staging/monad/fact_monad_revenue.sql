{{config(materialized="table", snowflake_warehouse="MONAD")}}

WITH
    fundamental_data AS (
        SELECT 
            raw_date AS date
            , SUM(gas) AS fees_native
        FROM {{ ref("fact_monad_transactions_v2") }}
        GROUP BY 1
    )
    , base_fees AS (
        SELECT
            date
            , SUM(base_fee_per_gas * gas_used / 1e18) AS base_fees_native
        FROM {{ source("MONAD_DUNE", "blocks") }}
        GROUP BY 1
    )
SELECT 
    fundamental_data.date
    , fundamental_data.fees_native
    , base_fees.base_fees_native
    , fundamental_data.fees_native - base_fees.base_fees_native AS priority_fees_native
FROM fundamental_data
LEFT JOIN base_fees USING (date)