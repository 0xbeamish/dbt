-- SolCard top-up transfers on Solana.
-- Adapted from SolCard Dune query. SolCard uses a fee-based identification pattern:
--
-- Fee address: Af5qhcKbUaXBvWNycRUjNEKKSR3Msssz8V67MUs5ThL6
-- Solana addresses are base58-encoded (no lower() needed).
--
-- Note: This scans fact_solana_stablecoin_transfers twice (once for fee tx_hashes, once
-- for top-ups). A single-scan window function approach was considered but rejected —
-- it would require scanning the entire table without an address filter before applying
-- the window, which is worse on a 100B+ row table. Two filtered scans (tight address +
-- date range each) outperforms one unfiltered scan with a window function.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="SOLCARD",
        incremental_strategy="merge",
        unique_key=["tx_hash", "index"],
    )
}}

with fee_txns as (
    -- Identify transactions that include a fee transfer to the SolCard fee address
    select distinct tx_hash
    from {{ ref("fact_solana_stablecoin_transfers") }}
    where
        to_address = 'Af5qhcKbUaXBvWNycRUjNEKKSR3Msssz8V67MUs5ThL6'
        and date >= '2024-03-01' -- SolCard launch date
        {% if is_incremental() %}
            and date >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
)

-- Get the actual top-up transfers from those same transactions (excluding the fee transfer)
select
    t.tx_hash,
    t.index,
    t.date,
    t.from_address,
    'solana' as chain,
    t.symbol as token,
    t.transfer_volume
from {{ ref("fact_solana_stablecoin_transfers") }} t
inner join fee_txns f on t.tx_hash = f.tx_hash
where
    t.to_address != 'Af5qhcKbUaXBvWNycRUjNEKKSR3Msssz8V67MUs5ThL6'
    and t.date >= '2024-03-01' -- SolCard launch date
    {% if is_incremental() %}
        and t.date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
