{{
    config(
        materialized='table',
        snowflake_warehouse='ETHENA'
    )
}}

WITH 
    yield_fees AS (
        SELECT
            block_timestamp
            , to_address
            , amount_usd
        FROM {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
        WHERE 1=1
            AND LOWER(from_address) IN (
                                        LOWER('0x71e4f98e8f20c88112489de3dded4489802a3a87') --USDe Payout Multisig
                                        , LOWER('0xd0ec8cc7414f27ce85f8dece6b4a58225f273311') --USDe Partner Multisig for ByBit partnership
                                        , LOWER('0xf19c433C6b288e487b767595886321F89A3cBf17') --Aave Liquid Leverage Contract
                                    )
            AND LOWER(contract_address) IN (
                                            LOWER('0x6B175474E89094C44Da98b954EedeAC495271d0F') --DAI
                                            , LOWER('0xdAC17F958D2ee523a2206206994597C13D831ec7') --USDT
                                            , LOWER('0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48') --USDC
                                            , LOWER('0xde17a000ba631c5d7c2bd9fb692efea52d90dee2') --USDN                                    
                                        )
            AND LOWER(to_address) IN (
                                        LOWER('0x2b5ab59163a6e93b4486f6055d33ca4a115dd4d5') --Ethena Reserve Fund
                                        , LOWER('0xf2fa332bd83149c66b09b45670bce64746c6b439') --Staking Rewards Distributor
                                        , LOWER('0x8f0ee0393eae7fc1638bd7860a3fec6a663786ae') --Copper
                                    )
    )

select
    DATE(yf.block_timestamp) AS date, 
    SUM(CASE WHEN LOWER(to_address) = LOWER('0x2b5ab59163a6e93b4486f6055d33ca4a115dd4d5') THEN amount_usd ELSE 0 END) AS other_fee_allocation, 
    SUM(CASE WHEN LOWER(to_address) = LOWER('0xf2fa332bd83149c66b09b45670bce64746c6b439') THEN amount_usd ELSE 0 END) AS staking_fee_allocation, 
    SUM(CASE WHEN LOWER(to_address) = LOWER('0x8f0ee0393eae7fc1638bd7860a3fec6a663786ae') THEN amount_usd ELSE 0 END) AS foundation_fee_allocation, 
    SUM(amount_usd) AS yield_fees
FROM yield_fees yf
GROUP BY 1
ORDER BY 1 DESC