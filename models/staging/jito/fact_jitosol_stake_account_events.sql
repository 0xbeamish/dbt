{{
    config(
        materialized="incremental",
        snowflake_warehouse="JITO",
        unique_key=["tx_id", "instruction_index", "inner_index"]
    )
}}

-- Intermediate table created because downstream fact_jitosol_stake_accounts query has to process rows through a UDF. Snowflake's query optimizer
-- forces the UDF to be applied to every row in the dataset, even if the row is filtered out by the WHERE clause. Creating an intermediate table 
-- allows us to apply the UDF only to the rows that are relevant to the downstream query.

SELECT 
    block_timestamp,
    tx_id,
    instruction_index,
    inner_index,
    program_id,
    instruction:data as data,
    instruction:accounts as accounts
FROM {{ source('SOLANA_FLIPSIDE', 'fact_events_inner') }}
WHERE 1=1
    -- Apply fast filters FIRST to reduce dataset
    {% if is_incremental() %}
        AND block_timestamp >= (select dateadd('day', -1, max(block_timestamp)) from {{ this }})
    {% else %}
        AND block_timestamp > '2022-11-01'
    {% endif %}
    AND program_id = 'SPoo1Ku8WFXoNDMHPsrGSTSG1Y47rzgn41SLUNakuHy'
    AND contains(instruction:accounts, '6iQKfEyhr3bZMotVkW6beNZz5CPAkiwvgV2CTje9pVSS')

UNION ALL 


SELECT 
    block_timestamp,
    tx_id,
    index as instruction_index,
    -1 as inner_index,  
    program_id,
    instruction:data as data,
    instruction:accounts as accounts
FROM {{ source('SOLANA_FLIPSIDE', 'fact_events') }}
WHERE 1=1
    -- Apply fast filters FIRST to reduce dataset
    {% if is_incremental() %}
        AND block_timestamp >= (select dateadd('day', -1, max(block_timestamp)) from {{ this }})
    {% else %}
        AND block_timestamp > '2022-11-01'
    {% endif %}
    AND program_id = 'SPoo1Ku8WFXoNDMHPsrGSTSG1Y47rzgn41SLUNakuHy'
    AND contains(instruction:accounts, '6iQKfEyhr3bZMotVkW6beNZz5CPAkiwvgV2CTje9pVSS')