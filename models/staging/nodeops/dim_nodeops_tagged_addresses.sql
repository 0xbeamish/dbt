{{
    config(
        materialized="table",
        snowflake_warehouse="nodeops"
    )
}}

SELECT * FROM VALUES
    -- Ethereum
    ('0x2F714d7b9A035d4ce24af8d9b6091c07E37f43Fb', 'NODE Token (ERC20)', 'nodeops', 'ethereum', TRUE, TRUE, NULL, CURRENT_TIMESTAMP()),
    ('0xA516F018D5ac6d086a04bBB1A8ECb00eB61a970a', 'NODE OFT Adapter (LayerZero)', 'nodeops', 'ethereum', FALSE, FALSE, NULL, CURRENT_TIMESTAMP()),
    ('0x2080FeE444118AFCe30fCb749802C18c0a980dB7', 'Burn Address', 'nodeops', 'ethereum', FALSE, FALSE, NULL, CURRENT_TIMESTAMP()),

    -- Arbitrum
    ('0x2F714d7b9A035d4ce24af8d9b6091c07E37f43Fb', 'NODE OFT', 'nodeops', 'arbitrum', TRUE, TRUE, NULL, CURRENT_TIMESTAMP()),
    ('0x2080FeE444118AFCe30fCb749802C18c0a980dB7', 'Airdrop Pool', 'nodeops', 'arbitrum', FALSE, FALSE, NULL, CURRENT_TIMESTAMP()),
    ('0x808A4650e2e27E0051db16c3089888cc92662e52', 'Staking', 'nodeops', 'arbitrum', FALSE, FALSE, NULL, CURRENT_TIMESTAMP()),
    ('0x1BCe1330E93D08f2996fDaEd23a9168B9e3ed090', 'Node → Credits Converter', 'nodeops', 'arbitrum', FALSE, FALSE, NULL, CURRENT_TIMESTAMP()),
    ('0xcDfC2Cc484E5Cf5669d34BA44260C83c4279f7B2', 'Provider Collateral', 'nodeops', 'arbitrum', FALSE, FALSE, NULL, CURRENT_TIMESTAMP()),
    ('0xC02ADd3D60aF95Bd7652D68c7D510F0d52f994Ef', 'Order Registry', 'nodeops', 'arbitrum', FALSE, FALSE, NULL, CURRENT_TIMESTAMP()),
    ('0xa0E244185Ba5b54f1E9E787009a15bEC7334501a', 'Revenue Vault', 'nodeops', 'arbitrum', FALSE, FALSE, NULL, CURRENT_TIMESTAMP()),

    -- BSC
    ('0x2F714d7b9A035d4ce24af8d9b6091c07E37f43Fb', 'NODE OFT', 'nodeops', 'bsc', TRUE, TRUE, NULL, CURRENT_TIMESTAMP()),
    ('0xcbA485746Fe9A96E56f264c750c4025b135129Df', 'Staking', 'nodeops', 'bsc', FALSE, FALSE, NULL, CURRENT_TIMESTAMP())
AS t(address, name, artemis_application_id, chain, is_token, is_fungible, type, last_updated)