{{config(materialized="table", snowflake_warehouse="SQUADS")}}

with
    squads_address_tags as (
        select
            json_raw:account_address::string as account_address
            , json_raw:product::string as product
            , json_raw:program_id::string as program_id
            , json_raw:vaults::variant as vaults
            , last_modified
        from {{source("PROD_LANDING", "raw_squads_addresses_json")}}
        where last_modified is not null
        qualify row_number() over (partition by account_address order by last_modified desc) = 1
    )
    , flattend_vaults as (
        select
            account_address
            , product
            , program_id
            , value::string as vault_address
        from squads_address_tags, 
        lateral flatten(input => vaults)
    )


select
    account_address
    , product
    , program_id
    , vault_address
from flattend_vaults