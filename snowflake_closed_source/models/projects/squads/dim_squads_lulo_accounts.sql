{{ config(materialized='table', snowflake_warehouse='SQUADS') }}

select distinct instruction:accounts[0]::string as vault_account, instruction:accounts[7]::string as lulo_account
from {{ source('SOLANA_FLIPSIDE', 'fact_events_inner') }}
where program_id = 'FL3X2pRsQ9zHENpZSKDRREtccwJuei8yg9fwDu9UN69Q'
and instruction_program_id in (
    'SMRTzfY6DfH5ik3TKiyLFfXexV8uSG3d2UksSCYdunG'
    , 'SQDS4ep65T869zMMBKyuUq6aD6EgTu8psMjkvj52pCf'
    , 'SMPLecH534NA9acpos4G6x7uf3LWbCAwZQE9e8ZekMu'
) and substr(instruction:data::string, 0, 4) = 'PhiN'
union all
select INSTRUCTION:accounts[1]::string as vault_address, INSTRUCTION:accounts[9]::string as lulo_account
from {{ source('SOLANA_FLIPSIDE', 'fact_events') }}
where
    program_id = 'FL3X2pRsQ9zHENpZSKDRREtccwJuei8yg9fwDu9UN69Q'
    and INSTRUCTION:data::string = 'aDd3igVmSXw'
    and block_timestamp >= '2025-11-21'
    and INSTRUCTION:accounts[1]::string in (select vault_address from {{ ref("dim_squads_address_tags") }} )
