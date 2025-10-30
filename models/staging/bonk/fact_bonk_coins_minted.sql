{{
    config(
        materialized='table',
        snowflake_warehouse='BONK',
    )
}}


SELECT DISTINCT
    f.block_timestamp::date AS date,
    instr.value:parsed:info:mint::string AS mint_address,
    instr.value:parsed:info:amount::number as total_supply,
    instr.value
FROM {{ source('SOLANA_FLIPSIDE', 'fact_events') }} f,
    LATERAL FLATTEN(input => PARSE_JSON(f.inner_instruction):instructions) instr,
    LATERAL FLATTEN(input => PARSE_JSON(f.instruction):accounts) acc,
    LATERAL FLATTEN(input => f.signers, outer => TRUE) s
WHERE f.program_id = 'LanMV9sAd7wArD4vJFi2qDdfnVhFxYSUg6eADduJ3uj'
    AND instr.value:parsed:type::string IN ('mintTo')
    AND acc.value::string IN (
    'FfYek5vEz23cMkWsdJwG2oa6EphsvXSHrGpdALN4g6W1',
    'BuM6KDpWiTcxvrpXywWFiw45R2RNH8WURdvqoTDV1BW4'
    )
    AND f.succeeded = TRUE
