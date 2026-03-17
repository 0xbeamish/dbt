{{
    config(
        materialized="incremental",
        unique_key=["date", "mint_address"],
        incremental_strategy="merge",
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
    {% if is_incremental() %}
    AND f.block_timestamp >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}