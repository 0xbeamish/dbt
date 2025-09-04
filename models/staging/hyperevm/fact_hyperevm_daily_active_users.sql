{{ 
    config(
        materialized='incremental',
        snowflake_warehouse='HYPEREVM',
        unique_key=['date', 'token'],
        incremental_strategy='merge',
    )
}}

-- Creating a new dau metric for HyperEVM
-- Bridge wants distinct to_addresses included in the dau calculation as well

WITH unioned AS (
    SELECT 
        DATE_TRUNC(DAY, t.block_timestamp) AS date
        , symbol
        , t.from_address AS address
    FROM {{ ref('fact_hyperevm_stablecoin_transfers') }} t
    INNER JOIN {{ ref('dim_hyperevm_eoa_addresses') }} eoa ON t.from_address = eoa.address
    {% if is_incremental() %}
        WHERE t.block_timestamp >= (SELECT MAX(this.date) FROM {{ this }} AS this)
    {% endif %}
    UNION 
    -- adding to_address here to include stablecoin recipients per Bridge's request
    SELECT 
        DATE_TRUNC(DAY, t.block_timestamp) AS date
        , symbol
        , t.to_address AS address
    FROM {{ ref('fact_hyperevm_stablecoin_transfers') }} t
    INNER JOIN {{ ref('dim_hyperevm_eoa_addresses') }} eoa ON t.to_address = eoa.address
    {% if is_incremental() %}
        WHERE t.block_timestamp >= (SELECT MAX(this.date) FROM {{ this }} AS this)
    {% endif %}
)

SELECT 
    date 
    , symbol AS token
    , COUNT(DISTINCT(address)) AS stablecoin_dau
FROM unioned
GROUP BY 1, 2