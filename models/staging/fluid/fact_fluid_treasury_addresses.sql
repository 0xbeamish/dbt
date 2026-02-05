{{
    config(
        materialized="table",
        snowflake_warehouse="FLUID",
    )
}}

-- Fluid Protocol Treasury Addresses
-- Source: User-provided treasury addresses for multi-chain deployment
-- Chains: Ethereum (2 addresses), Arbitrum, Avalanche, Optimism, Polygon

SELECT * FROM VALUES
    -- Ethereum Treasury Addresses
    ('0x1d29756e8f7b091ce6c11a35980de79c7eda5d1f', null, 'instadapp', 'ethereum', FALSE, FALSE, 'treasury', CURRENT_TIMESTAMP()),
    ('0x28849d2b63fa8d361e5fc15cb8abb13019884d09', null, 'instadapp', 'ethereum', FALSE, FALSE, 'treasury', CURRENT_TIMESTAMP()),

    -- Arbitrum Treasury Address
    ('0xf81ab897e3940e95d749ff2e1f8d38f9b7cbe3cf', null, 'instadapp', 'arbitrum', FALSE, FALSE, 'treasury', CURRENT_TIMESTAMP()),

    -- Avalanche Treasury Address
    ('0xe06d0b1752e60687c0ea5abbe006d3368fdcdcc1', null, 'instadapp', 'avalanche', FALSE, FALSE, 'treasury', CURRENT_TIMESTAMP()),

    -- Optimism Treasury Address
    ('0xdaf12965b3d5bf60843aa1fb0d7826a9922aafc0', null, 'instadapp', 'optimism', FALSE, FALSE, 'treasury', CURRENT_TIMESTAMP()),

    -- Polygon Treasury Address
    ('0x6e9d36eaec63bc3ad4a47fb0d7826a9922aafc22', null, 'instadapp', 'polygon', FALSE, FALSE, 'treasury', CURRENT_TIMESTAMP())

AS t(address, name, artemis_application_id, chain, is_token, is_fungible, type, last_updated)
