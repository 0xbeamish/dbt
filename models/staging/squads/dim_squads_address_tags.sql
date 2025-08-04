{{config(materialized="table")}}

with
    squads_address_tags as (
        select
            json_raw:account_address::string as account_address
            , json_raw:pda_index::number as pda_index
            , json_raw:product::string as product
            , json_raw:program_id::string as program_id
            , json_raw:vault_address::string as vault_address
        from {{source("PROD_LANDING", "raw_squads_addresses_json")}}
    )
select
    account_address
    , pda_index
    , product
    , program_id
    , vault_address
from squads_address_tags
qualify row_number() over (partition by vault_address order by vault_address desc) = 1