-- Tria card stablecoin transfers on Solana.
-- Identifies Tria card transactions by program call, then joins to stablecoin transfers.
--
-- Program: 26DkA98jjctzPkBEteUsN935CR4dsKx3XvjrtE7MeL4a
-- Dune instruction discriminator: 0x01233a5a49d9e2d0 (first 8 bytes of instruction data)
-- Tokens: USDC + USDT only
--
-- Note: We filter by program_id on fact_events (indexed, fast). The Dune query also
-- filters on an instruction discriminator — if program_id alone isn't selective enough
-- and volumes are inflated, add a discriminator check on instruction:data.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="TRIA",
        incremental_strategy="merge",
        unique_key=["tx_hash", "index", "token"],
    )
}}

with tria_txns as (
    -- Identify transactions that called the Tria program
    select distinct tx_id as tx_hash
    from {{ source('SOLANA_FLIPSIDE', 'fact_events') }}
    where
        program_id = '26DkA98jjctzPkBEteUsN935CR4dsKx3XvjrtE7MeL4a'
        and block_timestamp >= date('2025-08-15') -- Tria Solana launch date
        {% if is_incremental() %}
            and block_timestamp::date >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
)

-- Get USDC/USDT transfers from those Tria transactions
select
    t.tx_hash,
    t.index,
    t.date,
    t.from_address,
    'solana' as chain,
    t.symbol as token,
    t.transfer_volume
from {{ ref("fact_solana_stablecoin_transfers") }} t
inner join tria_txns e on t.tx_hash = e.tx_hash
where
    t.symbol in ('USDC', 'USDT')
    and t.date >= '2025-08-15' -- Tria Solana launch date
    {% if is_incremental() %}
        and t.date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
