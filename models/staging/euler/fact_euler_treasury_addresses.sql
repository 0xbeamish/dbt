{{
    config(
        materialized="table",
        snowflake_warehouse="EULER",
    )
}}

-- Euler Protocol Treasury Addresses
-- Source: User-provided treasury addresses for Ethereum
-- Tracks 2 treasury addresses on Ethereum mainnet

SELECT * FROM VALUES
    -- Ethereum Treasury Addresses
    ('0xcad001c30e96765ac90307669d578219d4fb1dce', null, 'euler', 'ethereum', FALSE, FALSE, 'treasury', CURRENT_TIMESTAMP()),
    ('0xc7c5afdb61e08be3e2fb09098412b5706eb5c550', null, 'euler', 'ethereum', FALSE, FALSE, 'treasury', CURRENT_TIMESTAMP())

AS t(address, name, artemis_application_id, chain, is_token, is_fungible, type, last_updated)
