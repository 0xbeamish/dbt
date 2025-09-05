{{
    config(
        materialized="table",
        snowflake_warehouse="PUMPFUN",
    )
}}

SELECT DISTINCT
   block_timestamp::date as date,
   acc.this[2]::string as mint_address
FROM {{ source("SOLANA_FLIPSIDE", "fact_events") }} f,
    LATERAL FLATTEN(input => PARSE_JSON(f.inner_instruction):instructions) instr,
    LATERAL FLATTEN(input => PARSE_JSON(f.instruction):accounts) acc,
WHERE f.program_id = '6EF8rrecthR5Dkzon8Nwu78hRvfCKubJ14M5uBEwF6P'
    AND instr.value:parsed:type::string IN ('burn')
    AND f.succeeded = TRUE