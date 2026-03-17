{{ config(materialized="table", snowflake_warehouse=var('tempo_warehouse', 'NEXTGEN_TEMPO_SMALL')) }}

select
    null::string as contract_address
    , null::string as creator_address
    , null::timestamp as created_at
    , null::number as block_number
where false
