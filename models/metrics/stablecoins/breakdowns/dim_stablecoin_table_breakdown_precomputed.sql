{{
    config(
        materialized='table',
        snowflake_warehouse='STABLECOIN_V2_LG'
    )
}}

WITH base as (
    SELECT
        *,
        ROW_NUMBER() OVER (PARTITION BY symbol ORDER BY stablecoin_supply DESC) as chain_rank,
        ROW_NUMBER() OVER (PARTITION BY chain ORDER BY stablecoin_supply DESC) as symbol_rank
    FROM {{ ref('dim_stablecoin_table_breakdown') }}
    WHERE
      DATE(date) = (SELECT DATE(MAX(date)) FROM {{ ref('dim_stablecoin_table_breakdown') }})
)
SELECT
    * exclude(chain_rank, symbol_rank)
FROM
    base
WHERE
    chain_rank <= 500

UNION

SELECT
    * exclude(chain_rank, symbol_rank)
FROM
    base
WHERE
    symbol_rank <= 500
