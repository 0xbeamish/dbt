{{ 
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date", "contract_address", "address"],
        snowflake_warehouse="ONDO",
    )
}}

WITH
    date_token_spine AS (
        SELECT 
            ds.date
            , ta.token
            , ta.token_address AS contract_address
        FROM {{ ref("dim_date_spine") }} ds
        CROSS JOIN {{ ref("dim_ondo_token_addresses") }} ta
        WHERE 1=1
            AND ta.chain = 'bsc'
            AND DATE(ds.date) >= (SELECT MIN(date) FROM {{ ref("dim_ondo_token_addresses") }}) -- This would get the date when the first token was created
            AND DATE(ds.date) <= TO_DATE(SYSDATE())
    )
    , daily_transfers AS (
        SELECT 
            dts.date
            , dts.token
            , dts.contract_address
            , ez.from_address
            , ez.to_address
            , ez.raw_amount / POW(10, 18) AS amount_native
        FROM date_token_spine dts
        INNER JOIN {{ source("BSC_FLIPSIDE", "ez_token_transfers") }} ez 
            ON LOWER(dts.contract_address) = LOWER(ez.contract_address)
            AND DATE(ez.block_timestamp) = dts.date
        {% if is_incremental() %}
            AND DATE(ez.block_timestamp) >= (SELECT MAX(date) FROM {{ this }})
        {% endif %}
    )
    , unique_addresses AS (
        SELECT DISTINCT address
        FROM (
            SELECT DISTINCT from_address AS address
            FROM daily_transfers
            UNION ALL
            SELECT DISTINCT to_address AS address
            FROM daily_transfers
        )
        WHERE address <> LOWER('0x0000000000000000000000000000000000000000')
    )
    , daily_flows AS (
        SELECT 
            date,
            token,
            contract_address,
            to_address AS address,
            SUM(amount_native) AS inflow,
            0 AS outflow
        FROM daily_transfers
        GROUP BY 1, 2, 3, 4

        UNION ALL

        SELECT 
            date,
            token,
            contract_address,
            from_address AS address,
            0 AS inflow,
            SUM(amount_native) AS outflow
        FROM daily_transfers
        GROUP BY 1, 2, 3, 4
    )

    , net_flows AS (
        SELECT 
            date,
            token,
            contract_address,
            address,
            SUM(inflow - outflow) AS net_flow
        FROM daily_flows
        GROUP BY 1, 2, 3, 4
    )

    , address_date_spine AS (
        SELECT 
            dts.date,
            ua.address,
            dts.token,
            dts.contract_address
        FROM date_token_spine dts
        CROSS JOIN unique_addresses ua
    )

    , cumulative_balances AS (
        SELECT 
            ads.date,
            ads.token,
            ads.contract_address,
            ads.address,
            SUM(COALESCE(nf.net_flow, 0)) 
                OVER (PARTITION BY ads.address, ads.token ORDER BY ads.date ROWS UNBOUNDED PRECEDING)
            AS balance
        FROM address_date_spine ads
        LEFT JOIN net_flows nf 
            ON ads.date = nf.date
            AND ads.token = nf.token
            AND ads.address = nf.address
    )
SELECT 
    DATE(date) AS date,
    token,
    contract_address,
    address,
    balance
FROM cumulative_balances
WHERE balance IS NOT NULL
