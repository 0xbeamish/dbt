{{
    config(
        materialized="table",
        snowflake_warehouse="MONAD",
    )
}}

-- Gearbox V3 TVL addresses on Monad
-- Columns: address, name, artemis_application_id, chain, is_token, is_fungible, type, last_updated
-- Source: Gearbox V3 pools from seed data

SELECT
    lower('0x6b343f7b797f1488aa48c49d540690f2b2c89751') as address,
    'Gearbox' as name,
    'gearbox' as artemis_application_id,
    'monad' as chain,
    false as is_token,
    false as is_fungible,
    'lending_pool' as type,
    TO_TIMESTAMP_NTZ('2025-01-21 00:00:00') as last_updated

UNION ALL

SELECT
    lower('0xc4173359087ce643235420b7bc610d9b0cf2b82d') as address,
    'Gearbox' as name,
    'gearbox' as artemis_application_id,
    'monad' as chain,
    false as is_token,
    false as is_fungible,
    'lending_pool' as type,
    TO_TIMESTAMP_NTZ('2025-01-21 00:00:00') as last_updated

UNION ALL

SELECT
    lower('0x09ca6b76276ec0682adb896418b99cb7e44a58a0') as address,
    'Gearbox' as name,
    'gearbox' as artemis_application_id,
    'monad' as chain,
    false as is_token,
    false as is_fungible,
    'lending_pool' as type,
    TO_TIMESTAMP_NTZ('2025-01-21 00:00:00') as last_updated

UNION ALL

SELECT
    lower('0x34752948b0dc28969485df2066ffe86d5dc36689') as address,
    'Gearbox' as name,
    'gearbox' as artemis_application_id,
    'monad' as chain,
    false as is_token,
    false as is_fungible,
    'lending_pool' as type,
    TO_TIMESTAMP_NTZ('2025-01-21 00:00:00') as last_updated
