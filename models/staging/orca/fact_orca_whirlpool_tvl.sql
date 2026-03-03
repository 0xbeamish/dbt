{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        snowflake_warehouse="ORCA",
    )
}}

with raw_balances as (
    {{ forward_filled_address_balances(
        chain='solana',
        artemis_application_id='orca',
        type='spot_pool'
    ) }}
)

select *
from raw_balances
where balance_native >= 0
