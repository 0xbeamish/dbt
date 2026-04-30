{{ 
    config(
        materialized = 'table',
        snowflake_warehouse='HYPERLIQUID'
    )
}}

-- 1. Stablecoins used as collateral for perp positions
-- 2. Spot stablecoins that are involved in active (unfilled) orders; Clarification: Spot stablecoin balances of users that have placed an order that day
-- 3. Stablecoins in vaults incl HLP

WITH quote_assets AS (
    SELECT DISTINCT quote_asset AS token
    FROM {{ ref('fact_hyperliquid_trades') }}
)

-- 1. perp collateral
, isolated_collateral_per_user AS (
    SELECT 
        date
        , from_address
        , base_asset
        , quote_asset
        , margin_used
        , leverage_type
    FROM {{ source('PC_DBT_DB', 'fact_hyperliquid_perp_balances') }}
    WHERE leverage_type = 'isolated'
    QUALIFY ROW_NUMBER() OVER (PARTITION BY date, from_address, base_asset ORDER BY timestamp DESC) = 1
)

, cross_collateral_per_user AS (
    SELECT 
        date
        , from_address
        , base_asset
        , quote_asset
        , cross_maintenance_margin_used AS margin_used -- using cross_maintenance_margin_used here because it's the amount of collateral that is required to maintain all cross positions
        , leverage_type
    FROM {{ source('PC_DBT_DB', 'fact_hyperliquid_perp_balances') }}
    WHERE leverage_type = 'cross'
    QUALIFY ROW_NUMBER() OVER (PARTITION BY date, from_address ORDER BY timestamp DESC) = 1 -- don't need to look at base_asset here because cross_maintenance_margin applies across all cross positions
)

, unioned AS (
    SELECT * FROM isolated_collateral_per_user
    UNION 
    SELECT * FROM cross_collateral_per_user
)

, total_collateral_per_quote_asset_per_day AS (
    SELECT 
        date 
        , quote_asset
        , SUM(margin_used) AS margin_used
    FROM unioned
    GROUP BY 1, 2
)

-- 2. spot stablecoin balances for quote_assets for active users per day
, active_users AS (
    SELECT DISTINCT
        date 
        , from_address
    FROM {{ source('PC_DBT_DB', 'fact_hyperliquid_node_order_statuses_hourly') }}
)

, total_spot_balances AS (
    SELECT 
        sb.date
        , sb.base_asset -- need to use base_asset here because this represents the actual spot holding
        ,  SUM(sb.total) AS total
    FROM {{ source('PC_DBT_DB', 'fact_hyperliquid_spot_balances') }} sb
    WHERE EXISTS (
        SELECT 1
        FROM active_users au
        WHERE sb.date = au.date
        AND sb.from_address = au.from_address
    )
    AND base_asset IN (
        'USDC'
        , 'USDT0'
        , 'USDH'
        , 'FEUSD'
        , 'USDE'
        , 'USDHL'
        , 'USDHL'
    ) -- only include quote_assets
    and sb.from_address not in (
        '0x20000000000000000000000000000000000000f1'
        , '0x20000000000000000000000000000000000000eb'
        , '0x59aca060ff4911d73dcf5dbd1ebbf3950424054f'
        , '0x2000000000000000000000000000000000000123'
        , '0x20000000000000000000000000000000000000ef'
        , '0x200000000000000000000000000000000000010c'
    )
    GROUP BY 1, 2
)

-- 3. stablecoins in vaults; I'm using the TVL of the vaults as that is the present value if that vault were to close and all depositors were to withdraw
, hlp_vaults AS (
    WITH daily_hlp_balances AS (
        SELECT 
            date 
            , from_address
            , quote_asset 
            , margin_summary_account_value AS value 
        FROM {{ source('PC_DBT_DB', 'fact_hyperliquid_perp_balances') }}
        WHERE from_address IN (
            '0xdfc24b077bc1425ad1dea75bcb6f8158e10df303', -- HLP
            '0x010461c14e146ac35fe42271bdc1134ee31c703a', -- HLP Strategy A
            '0x2e3d94f0562703b25c83308a05046ddaf9a8dd14', -- HLP Liquidator
            '0x31ca8395cf837de08b24da3f660e77761dfb974b', -- HLP Strategy B
            '0xb0a55f13d22f66e6d495ac98113841b2326e9540' -- HLP Liquidator 2
        )
        QUALIFY ROW_NUMBER() OVER (PARTITION BY date, from_address, quote_asset ORDER BY timestamp DESC) = 1 -- get last balance per child vault, per quote asset, per day
    )

    SELECT 
        date
        , quote_asset
        , SUM(value) AS value
    FROM daily_hlp_balances
    GROUP BY 1, 2
)

, final AS (
    SELECT 
        date 
        , quote_asset AS token 
        , margin_used AS active_supply
    FROM total_collateral_per_quote_asset_per_day
    UNION ALL 
    SELECT 
        date 
        , base_asset AS token 
        , total AS active_supply
    FROM total_spot_balances
    UNION ALL 
    SELECT 
        date 
        , quote_asset AS token 
        , value AS active_supply
    FROM hlp_vaults
)

SELECT 
    date 
    , token 
    , SUM(active_supply) AS active_supply
FROM final
GROUP BY 1, 2
