{{
    config(
        materialized="incremental",
        unique_key="unique_id",
        incremental_strategy="merge",
        snowflake_warehouse="BSC_TVL_WH"
    )
}}

-- Calculates TVL for Avalon Labs across all deployed chains
-- Uses forward_filled_address_balances macro to get token balances for all Avalon addresses
-- Aggregates lending pools, CDP vaults, and treasury contracts

-- Ethereum TVL
with ethereum_tvl as (
    {{ forward_filled_address_balances('ethereum', 'avalon_labs', 'lending_pool') }}
),

-- BSC TVL
bsc_tvl as (
    {{ forward_filled_address_balances('bsc', 'avalon_labs', 'lending_pool') }}
),

-- Union all chains
all_chains as (
    select * from ethereum_tvl
    union all
    select * from bsc_tvl
)

select
    date
    , contract_address
    , symbol
    , address
    , balance_raw
    , balance_native
    , price
    , balance
    , artemis_application_id
    , type
    , chain
    , unique_id
from all_chains
where balance is not null
and address <> '0x02fedcff97942fe28e8936cdc3d7a480fdd248f0' -- Need to filter this out to match DFL, keeping it in labeling system though.
