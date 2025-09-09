{{config(materialized="table", snowflake_warehouse="ETHENA")}}

WITH
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2023-11-20' AND date < TO_DATE(SYSDATE())
    )
    , raw_deltas AS (
        SELECT 
            DATE(block_timestamp) AS date
            , LOWER(from_address) AS address
            , -SUM(amount) AS delta
        FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
        WHERE LOWER(contract_address) = LOWER('0x4c9edd5852cd905f086c759e8383e09bff1e68b3')
        GROUP BY 1,2
        UNION ALL
        SELECT 
            DATE(block_timestamp) AS date
            , LOWER(to_address) AS address
            , SUM(amount) AS delta
        FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
        WHERE LOWER(contract_address) = LOWER('0x4c9edd5852cd905f086c759e8383e09bff1e68b3')
        GROUP BY 1,2
    )
    , daily_deltas AS (
        SELECT 
            date
            , address
            , SUM(delta) AS delta
        FROM raw_deltas
        WHERE date IS NOT NULL
        GROUP BY 1,2
    )
    , sparse_balances AS (
        SELECT 
            date
            , address
            , SUM(delta) OVER (PARTITION BY address ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS balance
    FROM daily_deltas
    )
    , addr_universe AS (
        SELECT DISTINCT address FROM daily_deltas
    )
    , full_balances AS (
        SELECT 
            s.date,
            a.address,
            LAST_VALUE(b.balance IGNORE NULLS) OVER (
                PARTITION BY a.address ORDER BY s.date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            ) AS balance
        FROM date_spine s
        CROSS JOIN addr_universe a
        LEFT JOIN sparse_balances b ON b.address = a.address AND b.date = s.date
    )
    , latest_day AS (
        SELECT MAX(date) AS max_date FROM date_spine
    )
    , latest_snapshot AS (
        SELECT 
            f.address
            , f.balance
        FROM full_balances f
        JOIN latest_day ld ON f.date = ld.max_date
    )
    , top100 AS (
        SELECT address
        FROM (
            SELECT address, balance, RANK() OVER (ORDER BY balance DESC NULLS LAST) AS rnk
            FROM latest_snapshot
        )
        WHERE rnk <= 100
    )
SELECT 
    f.date
    , CASE
        WHEN e.name IS NOT NULL THEN e.name
        ELSE 'Other'
    END AS name
    , CASE WHEN SUM(COALESCE(f.balance, 0)) < 0 THEN 0 ELSE SUM(COALESCE(f.balance, 0)) END AS balance
FROM full_balances f
JOIN top100 t ON t.address = f.address  
JOIN {{ ref("ethena_relevant_addresses") }} e ON e.address = f.address
GROUP BY 1, 2
ORDER BY f.date, balance DESC, name