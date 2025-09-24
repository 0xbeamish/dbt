{{
    config(
        materialized = 'incremental',
        unique_key = ['date', 'token'],
        incremental_strategy = 'merge',
        snowflake_warehouse = 'HYPERLIQUID',
    )
}}

WITH arbitrum_bridge_supply AS (
    SELECT 
        DATE
        , symbol AS token
        , SUM(stablecoin_supply) AS supply
    FROM {{ ref('ez_arbitrum_stablecoin_metrics_by_address_with_labels') }}
    WHERE LOWER(address) = LOWER('0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7') -- Hyperliquid: Deposit Bridge 2
    AND symbol = 'USDC'
    {% if is_incremental() %}
        AND date >= (SELECT MAX(this.date) FROM {{ this }} as this)
    {% endif %}
    GROUP BY 1, 2 -- including this as there are two USDC addresses
)

, usdt_bridge_supply AS (
    SELECT 
        DATE
        , 'USDT0' AS token
        , stablecoin_supply AS supply
    FROM {{ ref('ez_hyperevm_stablecoin_metrics_by_address_with_labels') }}
    WHERE address = '0x200000000000000000000000000000000000010c' -- this is the USDT0 system address on HyperEVM
    {% if is_incremental() %}
        AND date >= (SELECT MAX(this.date) FROM {{ this }} as this)
    {% endif %}
)

, usdh_bridge_supply AS (
    SELECT 
        DATE
        , 'USDH' AS token
        , stablecoin_supply AS supply
    FROM {{ ref('ez_hyperevm_stablecoin_metrics_by_address_with_labels') }}
    WHERE address = '0x2000000000000000000000000000000000000168' -- this is the USDH system address on HyperEVM
    {% if is_incremental() %}
        AND date >= (SELECT MAX(this.date) FROM {{ this }} as this)
    {% endif %}
)

, feusd_bridge_supply AS (
    SELECT 
        DATE
        , 'feUSD' AS token
        , stablecoin_supply AS supply
    FROM {{ ref('ez_hyperevm_stablecoin_metrics_by_address_with_labels') }}
    WHERE address = '0x20000000000000000000000000000000000000f1'
    {% if is_incremental() %}
        AND date >= (SELECT MAX(this.date) FROM {{ this }} as this)
    {% endif %}
)

, usde_bridge_supply AS (
    SELECT 
        DATE
        , 'USDe' AS token
        , stablecoin_supply AS supply
    FROM {{ ref('ez_hyperevm_stablecoin_metrics_by_address_with_labels') }}
    WHERE address = '0x20000000000000000000000000000000000000eb'
    {% if is_incremental() %}
        AND date >= (SELECT MAX(this.date) FROM {{ this }} as this)
    {% endif %}
)

, usdxl_bridge_supply AS (
    SELECT 
        DATE
        , 'USDXL' AS token
        , stablecoin_supply AS supply
    FROM {{ ref('ez_hyperevm_stablecoin_metrics_by_address_with_labels') }}
    WHERE address = '0x20000000000000000000000000000000000000ef'
    {% if is_incremental() %}
        AND date >= (SELECT MAX(this.date) FROM {{ this }} as this)
    {% endif %}
)

, usdhl_bridge_supply AS (
    SELECT 
        DATE
        , 'USDHL' AS token
        , stablecoin_supply AS supply
    FROM {{ ref('ez_hyperevm_stablecoin_metrics_by_address_with_labels') }}
    WHERE address = '0x2000000000000000000000000000000000000123'
    {% if is_incremental() %}
        AND date >= (SELECT MAX(this.date) FROM {{ this }} as this)
    {% endif %}
)

, unioned AS (
    SELECT * FROM arbitrum_bridge_supply
    UNION ALL
    SELECT * FROM usdt_bridge_supply
    UNION ALL
    SELECT * FROM usdh_bridge_supply
    UNION ALL
    SELECT * FROM feusd_bridge_supply
    UNION ALL
    SELECT * FROM usde_bridge_supply
    UNION ALL
    SELECT * FROM usdxl_bridge_supply
    UNION ALL
    SELECT * FROM usdhl_bridge_supply
)

SELECT 
    date
    , token
    , SUM(supply) AS supply
FROM unioned
GROUP BY 1, 2