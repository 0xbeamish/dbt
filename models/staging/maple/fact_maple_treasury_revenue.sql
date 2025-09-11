{{
    config(
        materialized="table",
        snowflake_warehouse="MAPLE",
    )
}}

WITH 
    treasury_inflow AS (
        SELECT
            DATE(tt.block_timestamp) AS date
            , tt.tx_hash
            , tt.symbol AS token
            , CASE 
                WHEN ftlm.pool_name IS NULL THEN 'Open Term Loan'
                WHEN otlm.pool_name IS NULL THEN 'Fixed Term Loan'
                ELSE NULL
            END AS strategy
            , COALESCE(ftlm.pool_name, otlm.pool_name) AS pool_name
            , tt.from_address AS pool_id
            , tt.amount AS revenue_native
            , tt.amount_usd AS revenue
        FROM {{source('ETHEREUM_FLIPSIDE', 'ez_token_transfers')}} tt
        FULL JOIN {{source('MANUAL_STATIC_TABLES', 'maple_contract_addresses')}} ftlm ON LOWER(tt.from_address) = LOWER(ftlm.fixed_term_loan_manager)
        FULL JOIN {{source('MANUAL_STATIC_TABLES', 'maple_contract_addresses')}} otlm ON LOWER(tt.from_address) = LOWER(otlm.open_term_loan_manager)
        WHERE 1=1
            AND LOWER(tt.to_address) = LOWER('0xa9466eabd096449d650d5aeb0dd3da6f52fd0b19') 
            AND LOWER(tt.from_address) <> LOWER('0x0000000000000000000000000000000000000000')
            AND LOWER(tt.contract_address) <> LOWER('0x643c4e15d7d62ad0abec4a9bd4b001aa3ef52d66') -- exclude SYRUP transfers to treasury
    )
    , loan_creations AS (
        SELECT DISTINCT decoded_log:fundingLocker::string AS pool_id, 'v1' AS strategy, 'v1' AS pool_name
        FROM {{source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs')}}
        WHERE LOWER(contract_address) = LOWER('0x908cC851Bc757248514E060aD8Bd0a03908308ee')
            AND event_name = 'LoanCreated'
    )
    , instance_deployed AS (
        SELECT DISTINCT decoded_log:instance_::string AS pool_id, 'v1' AS strategy, 'v1' AS pool_name 
        FROM {{source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs')}}
        WHERE LOWER(contract_address) = LOWER('0x36a7350309b2eb30f3b908ab0154851b5ed81db0')
            AND event_name = 'InstanceDeployed'
    )
    , leftover_addresses AS (
        WITH raw(pool_id, strategy) AS (
          SELECT * FROM VALUES
            ('0x7951c7ef839e26f63da87a42c9a87986507f1c07', '1Inch'),
            ('0x94f98416ca0dc0310bcaeda0e16903e19307539f', 'Maple Labs'),
            ('0xa37ef5ab672d2dbf04f04f8a57fc8f35eaae4111', 'Uniswap'),
            ('0x5135274b1381af848a6ced31512007a576de0582', 'Uniswap'),
            ('0xdfdde84b117f038785a2b1805b10d5c4d616da08', 'v1'),
            ('0x08a0a73de696bdc6824f68e221b3fcf96bca07b6', 'Uniswap'),
            ('0x3daa5fb650d4f047d1beaf5378d50ed7ce4457c8', 'Uniswap'),
            ('0x9d551f41fed6fc27b719777c224dfecce170004d', 'EthereumPool'),
            ('0x9c74c5147653041239bb31c799c54767d9953f7d', 'v1'),
            ('0x23878914efe38d27c4d67ab83ed1b93a74d4086a', 'Aave'),
            ('0x7371da5ac817c05547da65a84eacd72d653027af', 'Balancer'),
            ('0x98c23e9d8f34fefb1b7bd6a91b7ff122f4e16f5c', 'Aave'),
            ('0x37305b1cd40574e4c5ce33f8e8306be057fd7341', 'Sky'),
            ('0x74cb3c1938a15e532cc1b465e3b641c2c7e40c2b', 'v1'),
            ('0x7f3d405784e14726b3671338e0a65c65bc3fbdb1', 'Balancer')
        )
        SELECT
          strategy,
          pool_id,
          CASE WHEN LOWER(strategy) <> 'v1' THEN 'DeFi Strategy' ELSE 'v1' END AS pool_name
        FROM raw   
    )
    
SELECT
    ti.date,
    ti.tx_hash,
    ti.token,

    CASE
        WHEN lc.strategy IS NOT NULL THEN lc.strategy
        WHEN id.strategy IS NOT NULL THEN id.strategy
        WHEN la.strategy IS NOT NULL THEN la.strategy
        ELSE ti.strategy
    END AS strategy,

    CASE
        WHEN lc.pool_name IS NOT NULL THEN lc.pool_name
        WHEN id.pool_name IS NOT NULL THEN id.pool_name
        WHEN la.pool_name IS NOT NULL THEN la.pool_name
        ELSE ti.pool_name
    END AS pool_name,

    CASE
        WHEN lc.pool_id IS NOT NULL THEN lc.pool_id
        WHEN id.pool_id IS NOT NULL THEN id.pool_id
        WHEN la.pool_id IS NOT NULL THEN la.pool_id
        ELSE ti.pool_id
    END AS pool_id,

    ti.revenue_native,
    ti.revenue
FROM treasury_inflow ti
LEFT JOIN loan_creations lc ON LOWER(lc.pool_id) = LOWER(ti.pool_id)
LEFT JOIN instance_deployed id ON LOWER(id.pool_id) = LOWER(ti.pool_id)
LEFT JOIN leftover_addresses la ON LOWER(la.pool_id) = LOWER(ti.pool_id)