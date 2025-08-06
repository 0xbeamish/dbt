{{
    config( 
        materialized="table",
        snowflake_warehouse="PANCAKESWAP_SM"
    )
}}

WITH addresses AS (
    SELECT '0x556B9306565093C855AEA9AE92A594704c2Cd59e' AS address UNION ALL --MasterChef V3 Contract on BSC
    SELECT '0x11904A8e60Bd756f48d20a6970ff86B7A43bC022' UNION ALL -- Old Treasury Address on BSC for PancakeSwap V2
    SELECT '0x7122C91049511b58A14Ce2CE10f1aCF318cc51d0' -- New Treasury Address on BSC for PancakeSwap V2
)

SELECT 
    address
    , NULL AS name
    , 'pancakeswap' AS artemis_application_id
    , 'bsc' AS chain
    , NULL AS is_token
    , NULL AS is_fungible
    , 'treasury' AS type
    , SYSDATE() AS last_updated
FROM addresses
