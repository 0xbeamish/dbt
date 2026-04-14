{{config(materialized="table", snowflake_warehouse="SQUADS")}}


select *
from {{ source('SOLANA_FLIPSIDE', 'fact_events_inner') }}
where program_id = 'FL3X2pRsQ9zHENpZSKDRREtccwJuei8yg9fwDu9UN69Q'
and instruction_program_id in (
    'SMRTzfY6DfH5ik3TKiyLFfXexV8uSG3d2UksSCYdunG'
    , 'SQDS4ep65T869zMMBKyuUq6aD6EgTu8psMjkvj52pCf'
    , 'SMPLecH534NA9acpos4G6x7uf3LWbCAwZQE9e8ZekMu'
) and substr(instruction:data::string, 0, 4) = 'PhiN'
