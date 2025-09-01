{{
    config(
        materialized = 'table',
        snowflake_warehouse = 'MAPLE'
    )
}}

with eth_prices as (
    select * from {{source('ETHEREUM_FLIPSIDE_PRICE', 'ez_prices_hourly')}}
    where is_native = True
)
, ftlm_fees as (
    WITH 
        ftlm_txs AS (
            SELECT DISTINCT LOWER(ez.tx_hash) AS tx_hash, ftlm.pool_id, ftlm.pool_name, ftlm.asset, ftlm.asset_id, ftlm.decimals
            FROM {{source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs')}} ez 
            JOIN {{ref('maple_contract_addresses')}} ftlm ON LOWER(ez.contract_address) = LOWER(ftlm.fixed_term_loan_manager)
        )
        , interest_fees AS (
            SELECT
                DATE(ez.block_timestamp) AS date
                , ez.contract_address
                , ftlm.pool_id
                , ftlm.pool_name
                , ftlm.asset
                , ftlm.asset_id
                , ftlm.decimals
                , ez.tx_hash
                , ez.decoded_log:netInterest_::float AS interest_fee_raw
            FROM {{source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs')}} ez 
            JOIN ftlm_txs ftlm ON LOWER(ez.tx_hash) = LOWER(ftlm.tx_hash)
            WHERE event_name = 'FundsDistributed'
        )
        , management_fees AS (
            SELECT
                DATE(ez.block_timestamp) AS date
                , ez.tx_hash
                , ez.contract_address
                , ez.decoded_log:delegateManagementFee_::float AS delegate_management_fee_raw
                , ez.decoded_log:platformManagementFee_::float AS platform_management_fee_raw
            FROM {{source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs')}} ez 
            WHERE 1=1
                AND LOWER(tx_hash) IN (SELECT LOWER(tx_hash) FROM ftlm_txs)
                AND event_name = 'ManagementFeesPaid'
        )
        , service_fees AS (
            SELECT
                DATE(block_timestamp) AS date
                , tx_hash
                , decoded_log:delegateServiceFee_::float AS delegate_service_fee_raw
                , decoded_log:platformServiceFee_::float AS platform_service_fee_raw
            FROM {{source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs')}} ez 
            WHERE 1=1
                AND LOWER(tx_hash) IN (SELECT LOWER(tx_hash) FROM ftlm_txs)
                AND event_name = 'ServiceFeesPaid'    
        )
        , daily_native_fees AS (
            SELECT
                i.date
                , i.pool_id
                , i.pool_name
                , i.asset
                , i.asset_id
                , SUM(i.interest_fee_raw / POW(10,i.decimals)) AS interest_fee_native
                , SUM(mf.delegate_management_fee_raw / POW(10,i.decimals)) AS delegate_management_fee_native
                , SUM(mf.platform_management_fee_raw / POW(10,i.decimals)) AS platform_management_fee_native
                , SUM(sf.delegate_service_fee_raw / POW(10,i.decimals)) AS delegate_service_fee_native
                , SUM(sf.platform_service_fee_raw / POW(10,i.decimals)) AS platform_service_fee_native
            FROM interest_fees i
            JOIN management_fees mf ON LOWER(i.tx_hash) = LOWER(mf.tx_hash) AND i.date = mf.date AND LOWER(i.contract_address) = LOWER(mf.contract_address)
            JOIN service_fees sf ON LOWER(i.tx_hash) = LOWER(sf.tx_hash) AND i.date = sf.date
            WHERE LOWER(i.tx_hash) <> LOWER('0xc2500c5bf2112cc39f80d314941d33b15e88a852b8e9a7ac4f9e7d6abdf89aad')
            GROUP BY 1,2,3,4,5
        )
        
    SELECT
        dnf.date
        , dnf.pool_id
        , dnf.pool_name
        , dnf.asset
        , dnf.interest_fee_native
        , dnf.delegate_management_fee_native 
        , dnf.platform_management_fee_native 
        , dnf.delegate_service_fee_native
        , dnf.platform_service_fee_native 
        , dnf.interest_fee_native * eph.price AS interest_fee
        , dnf.delegate_management_fee_native * eph.price AS delegate_management_fee
        , dnf.platform_management_fee_native * eph.price AS platform_management_fee
        , dnf.delegate_service_fee_native * eph.price AS delegate_service_fee
        , dnf.platform_service_fee_native * eph.price AS platform_service_fee
    FROM daily_native_fees dnf
    JOIN {{source('ETHEREUM_FLIPSIDE_PRICE', 'ez_prices_hourly')}} eph ON LOWER(dnf.asset_id) = LOWER(eph.token_address) AND DATE_TRUNC('hour', dnf.date) = eph.hour 
)

-- OTLM (448 rows)
, otlm_fees as (
    WITH 
        decoded_fees AS (
            SELECT
                DATE(ez.block_timestamp) AS date
                , ez.contract_address
                , otlm.pool_id
                , otlm.pool_name
                , otlm.asset
                , otlm.asset_id
                , otlm.decimals
                , ez.tx_hash
                , ez.decoded_log:netInterest_::float AS interest_fee_raw
                , ez.decoded_log:platformManagementFee_::float AS platform_management_fee_raw
                , ez.decoded_log:delegateManagementFee_::float AS delegate_management_fee_raw
                , ez.decoded_log:platformServiceFee_::float AS platform_service_fee_raw
                , ez.decoded_log:delegateServiceFee_::float AS delegate_service_fee_raw
            FROM {{source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs')}} ez 
            JOIN {{ref('maple_contract_addresses')}} otlm ON LOWER(ez.contract_address) = LOWER(otlm.open_term_loan_manager)
            WHERE ez.event_name = 'ClaimedFundsDistributed'
        )
        , daily_native_fees AS (
            SELECT
                date
                , pool_id
                , pool_name
                , asset
                , asset_id
                , SUM(interest_fee_raw / POW(10,decimals)) AS interest_fee_native
                , SUM(delegate_management_fee_raw / POW(10,decimals)) AS delegate_management_fee_native
                , SUM(platform_management_fee_raw / POW(10,decimals)) AS platform_management_fee_native
                , SUM(delegate_service_fee_raw / POW(10,decimals)) AS delegate_service_fee_native
                , SUM(platform_service_fee_raw / POW(10,decimals)) AS platform_service_fee_native
            FROM decoded_fees df
            GROUP BY 1,2,3,4,5
        )
        
    SELECT
        dnf.date
        , dnf.pool_id
        , dnf.pool_name
        , dnf.asset
        , dnf.interest_fee_native
        , dnf.delegate_management_fee_native 
        , dnf.platform_management_fee_native 
        , dnf.delegate_service_fee_native
        , dnf.platform_service_fee_native 
        , dnf.interest_fee_native * eph.price AS interest_fee
        , dnf.delegate_management_fee_native * eph.price AS delegate_management_fee
        , dnf.platform_management_fee_native * eph.price AS platform_management_fee
        , dnf.delegate_service_fee_native * eph.price AS delegate_service_fee
        , dnf.platform_service_fee_native * eph.price AS platform_service_fee
    FROM daily_native_fees dnf
    JOIN {{source('ETHEREUM_FLIPSIDE_PRICE', 'ez_prices_hourly')}} eph ON LOWER(dnf.asset_id) = LOWER(eph.token_address) AND DATE_TRUNC('hour', dnf.date) = eph.hour 
    ORDER BY date DESC
)
, agg as(
    SELECT
        *
    FROM ftlm_fees
    UNION ALL
    SELECT
        *
    FROM otlm_fees
)
SELECT * FROM agg 
WHERE pool_name is not null