{{
    config(
        materialized="incremental",
        snowflake_warehouse="MORPHO",
        unique_key=["date", "address", "contract_address", "chain"]
    )

}}

with eth_treasury as (
    {{ forward_filled_address_balances(chain='ethereum', artemis_application_id='morpho', type='treasury') }}
)
, base_treasury as (
    {{ forward_filled_address_balances(chain='base', artemis_application_id='morpho', type='treasury') }}
)
select * from eth_treasury
union all
select * from base_treasury