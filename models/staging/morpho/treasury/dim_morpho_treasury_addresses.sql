{{
    config(
        materialized="table",
        snowflake_warehouse="morpho",
    )
}}

SELECT * FROM VALUES
    -- Ethereum
    ('0xcBa28b38103307Ec8dA98377ffF9816C164f9AFa', null, 'morpho', 'ethereum', FALSE, FALSE, 'treasury', CURRENT_TIMESTAMP()),
    ('0xcBa28b38103307Ec8dA98377ffF9816C164f9AFa', null, 'morpho', 'base', FALSE, FALSE, 'treasury', CURRENT_TIMESTAMP())
AS t(address, name, artemis_application_id, chain, is_token, is_fungible, type, last_updated)