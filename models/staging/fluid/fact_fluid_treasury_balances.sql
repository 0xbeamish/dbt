{{
    config(
        materialized="incremental",
        snowflake_warehouse="FLUID",
        unique_key=["unique_id", "chain"],
    )
}}

-- Multi-chain treasury balance tracking for Fluid protocol
-- Tracks 7 treasury addresses across 6 chains (Ethereum has 2 addresses)

with ethereum_treasury as (
    {{ forward_filled_address_balances(chain='ethereum', artemis_application_id='instadapp', type='treasury') }}
)
, arbitrum_treasury as (
    {{ forward_filled_address_balances(chain='arbitrum', artemis_application_id='instadapp', type='treasury') }}
)
, avalanche_treasury as (
    {{ forward_filled_address_balances(chain='avalanche', artemis_application_id='instadapp', type='treasury') }}
)
, optimism_treasury as (
    {{ forward_filled_address_balances(chain='optimism', artemis_application_id='instadapp', type='treasury') }}
)
, polygon_treasury as (
    {{ forward_filled_address_balances(chain='polygon', artemis_application_id='instadapp', type='treasury') }}
)

select * from ethereum_treasury
union all
select * from arbitrum_treasury
union all
select * from avalanche_treasury
union all
select * from optimism_treasury
union all
select * from polygon_treasury
