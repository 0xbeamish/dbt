{{
    config(
        materialized="table",
        snowflake_warehouse="AVANTIS",
    )
}}

SELECT * FROM VALUES
    -- Base chain vault addresses
    ('0xe9fB8C70aF1b99F2Baaa07Aa926FCf3d237348DD', 'vault_manager', 'avantis', 'base', FALSE, FALSE, 'perps_pool', CURRENT_TIMESTAMP()),
    ('0x83084cb182162473d6feffcd3aa48ba55a7b66f7', 'senior_tranche', 'avantis', 'base', FALSE, FALSE, 'perps_pool', CURRENT_TIMESTAMP()),
    ('0x944766f715b51967e56afde5f0aa76ceacc9e7f9', 'junior_tranche', 'avantis', 'base', FALSE, FALSE, 'perps_pool', CURRENT_TIMESTAMP())
AS t(address, name, artemis_application_id, chain, is_token, is_fungible, type, last_updated)
