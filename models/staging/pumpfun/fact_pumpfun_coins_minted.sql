{{
    config(
        materialized="incremental",
        snowflake_warehouse="PUMPFUN",
        incremental_strategy="merge",
        unique_key=["date", "mint_address", "deployer"]
    )
}}


SELECT DISTINCT
    f.block_timestamp::date AS date,
    instr.value:parsed:info:mint::string AS mint_address,
    instr.value:parsed:info:amount::number as total_supply,
    instr.value:parsed:info:account::string as deployer,
    instr.value
FROM {{ source("SOLANA_FLIPSIDE", "fact_events") }} f,
    LATERAL FLATTEN(input => PARSE_JSON(f.inner_instruction):instructions) instr,
WHERE f.program_id = '6EF8rrecthR5Dkzon8Nwu78hRvfCKubJ14M5uBEwF6P'
    AND instr.value:parsed:type::string IN ('mintTo')
    AND f.succeeded = TRUE
    AND total_supply > 5000000000000
    {% if is_incremental() %}
        AND f.block_timestamp::date > (select dateadd(day, -3, max(date)) from {{ this }})
    {% endif %}