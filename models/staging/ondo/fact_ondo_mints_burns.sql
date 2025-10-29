{{
    config(
        materialized="table",
        incremental_strategy="merge",
        unique_key="date",
        snowflake_warehouse="ONDO"
    )
}}

WITH 
    mints_burns AS (
        SELECT 
            DATE(block_timestamp) as date
            , 'ethereum' as chain
            , ta.token
            , SUM (
                CASE WHEN LOWER(from_address) = LOWER('0x0000000000000000000000000000000000000000') THEN amount ELSE 0 END
            ) AS mints_native
            , SUM (
                CASE WHEN LOWER(to_address) = LOWER('0x0000000000000000000000000000000000000000') THEN amount ELSE 0 END
            ) AS burns_native
        FROM {{ ref("fact_ethereum_token_transfers") }} tt 
        INNER JOIN {{ ref("dim_ondo_token_addresses") }} ta ON LOWER(tt.contract_address) = LOWER(ta.token_address)
        WHERE 1=1
            AND ta.chain = 'ethereum'
            {% if is_incremental() %}
                AND DATE(tt.block_timestamp) >= (SELECT MAX(date) FROM {{ this }})
            {% endif %}
        GROUP BY 1, 2, 3

        UNION ALL 

        SELECT 
            DATE(block_timestamp) as date
            , 'bsc' as chain
            , ta.token
            , SUM (
                CASE WHEN LOWER(from_address) = LOWER('0x0000000000000000000000000000000000000000') THEN raw_amount / POW(10, 18) ELSE 0 END
            ) AS mints_native
            , SUM (
                CASE WHEN LOWER(to_address) = LOWER('0x0000000000000000000000000000000000000000') THEN raw_amount / POW(10, 18) ELSE 0 END
            ) AS burns_native
        FROM {{ source("BSC_FLIPSIDE", "ez_token_transfers") }} tt 
        INNER JOIN {{ ref("dim_ondo_token_addresses") }} ta ON LOWER(tt.contract_address) = LOWER(ta.token_address)
        WHERE 1=1
            AND ta.chain = 'bsc'
            {% if is_incremental() %}
                AND DATE(tt.block_timestamp) >= (SELECT MAX(date) FROM {{ this }})
            {% endif %}
        GROUP BY 1, 2, 3
    )
    , date_chain_token_spine AS (
        SELECT ds.date, ta.chain, ta.token
        FROM {{ ref("dim_date_spine") }} ds
        CROSS JOIN {{ ref("dim_ondo_token_addresses") }} ta
        WHERE 1=1
            AND ds.date >= (SELECT MIN(date) FROM {{ ref("dim_ondo_token_addresses") }}) -- This would get the date when the first token was created
            AND ds.date <= TO_DATE(SYSDATE())
    )
    , final AS (
        SELECT 
            dcs.date
            , dcs.chain
            , dcs.token
            , COALESCE(SUM(mb.mints_native), 0) as mints_native
            , COALESCE(SUM(mb.burns_native), 0) as burns_native
            , COALESCE(SUM(mb.mints_native), 0) - COALESCE(SUM(mb.burns_native), 0) as net_supply_change_native
        FROM date_chain_token_spine dcs
        LEFT JOIN mints_burns mb ON dcs.date = mb.date AND dcs.chain = mb.chain AND dcs.token = mb.token
        GROUP BY 1, 2, 3
    )
SELECT
    f.date
    , f.chain
    , f.token
    , f.mints_native
    , f.burns_native
    , f.net_supply_change_native
    , f.net_supply_change_native * gm.price AS net_supply_change 
    , SUM(f.net_supply_change_native) OVER (PARTITION BY f.chain, f.token ORDER BY f.date) AS net_shares_tokenized
FROM final f
LEFT JOIN {{ ref("fact_ondo_gm_market_data") }} gm ON f.date = DATE(gm.timestamp) AND LOWER(f.token) = LOWER(gm.symbol)
