{{
    config(
        materialized="table",
        snowflake_warehouse="KAIA",
    )
}}

-- https://docs.kaia.io/learn/transaction-fees -> States that KAIA follows similar structure as EIP 1559 where base fees are burned
SELECT
    BLOCK_TIME::date as date,
    SUM(GAS_USED * CAST(GAS_PRICE AS FLOAT) / 1e18) AS fees_native, --total fees
    SUM(GAS_USED * 25000000000 / 1e18) AS base_fee_native --portion of fees thats burned
FROM {{ source("KAIA_DUNE", "transactions") }}
WHERE SUCCESS = TRUE
group by 1