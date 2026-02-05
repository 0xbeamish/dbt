{{
    config(
        materialized="incremental",
        snowflake_warehouse="EULER",
        unique_key=["unique_id"],
    )
}}

-- Euler treasury balance tracking for Ethereum
-- Tracks 2 treasury addresses on Ethereum mainnet
-- Note: Filtering out negative balances due to data quality issues in source

with raw_balances as (
    {{ forward_filled_address_balances(chain='ethereum', artemis_application_id='euler', type='treasury') }}
)

select *
from raw_balances
where balance_native >= 0  -- Filter out negative balances (data quality issue)
