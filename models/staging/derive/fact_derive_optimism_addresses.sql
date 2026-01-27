{{
    config(
        materialized='table',
        snowflake_warehouse='OPTIMISM_TVL_WH'
    )
}}

/*
Derive (formerly Lyra) Vault Addresses on Optimism
- Must conform to dim_global_labeled_addresses required columns:
  address, name, artemis_application_id, chain, is_token, is_fungible, type, last_updated
- Addresses sourced from DeFiLlama adapter:
  https://github.com/DefiLlama/DefiLlama-Adapters/blob/main/projects/lyra-v2/index.js
- Vaults hold tokens bridged to the Derive chain for options/perps trading

Current vaults (prod_lyra_addresses.json):
- rsETH, sUSDe, DAI, sDAI, USDe, OP, OLAS, AAVE

Legacy vaults (prod_lyra-old_addresses.json):
- USDC, USDC.e, WETH, WBTC, USDT, SNX, wstETH
*/

WITH vault_addresses AS (
    SELECT * FROM (
        VALUES
        -- Current vaults (prod_lyra_addresses.json)
        ('0x44ed9cE901B367B1EF9DDBD4974C82A514c50DEc', 'Derive rsETH Vault'),
        ('0x5324c6d731a3d9D740e880929E2c952bA27408De', 'Derive sUSDe Vault'),
        ('0x43b019139946466A010c936a85df14C17C4159c0', 'Derive DAI Vault'),
        ('0x0464B37C067a60d391403d4bD1197870fB6aF2D0', 'Derive sDAI Vault'),
        ('0x76E57c252A86e7a9C7E06D2e0c427f878805eaB2', 'Derive USDe Vault'),
        ('0xf912e4a4157B535940f346d35e319554B5625578', 'Derive OP Vault'),
        ('0x23F2E0C64aE525948A8b13935d8c180D8590764b', 'Derive OLAS Vault'),
        ('0x8e875Cc9022666011D07239fC06DB95E7068FCd2', 'Derive AAVE Vault'),
        -- Legacy vaults (prod_lyra-old_addresses.json)
        ('0xDEf0bfBdf7530C75AB3C73f8d2F64d9eaA7aA98e', 'Derive USDC Vault (Legacy)'),
        ('0xBb9CF28Bc1B41c5c7c76Ee1B2722C33eBB8fbD8C', 'Derive USDC.e Vault (Legacy)'),
        ('0xdD4c717a69763176d8B7A687728e228597eAB86d', 'Derive WETH Vault (Legacy)'),
        ('0xE5967877065f111a556850d8f05b8DaD88edCEc9', 'Derive WBTC Vault (Legacy)'),
        ('0x44343AE5e9319b61c9DaD7876919eFdB03241b02', 'Derive USDT Vault (Legacy)'),
        ('0x8574CBC539c26Df9ec11bA283218268101ff10e1', 'Derive SNX Vault (Legacy)'),
        ('0xAA8f9D05599F1a5d5929c40342c06a5Da063a4dE', 'Derive wstETH Vault (Legacy)')
    ) AS t(address, name)
)

SELECT DISTINCT
    LOWER(address) AS address,
    name,
    'derive' AS artemis_application_id,
    'optimism' AS chain,
    NULL AS is_token,
    NULL AS is_fungible,
    'pool' AS type,
    CURRENT_TIMESTAMP() AS last_updated
FROM vault_addresses
