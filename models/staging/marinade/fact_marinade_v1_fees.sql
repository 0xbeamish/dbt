{{ config(
    materialized="incremental",
    snowflake_warehouse="MARINADE_LG",
    unique_key="date",
) }}

{#
    Marinade V1 fee model. Two revenue streams:
    1. unstaking_fees: Fees from liquidUnstake events, calculated using a dynamic fee curve
       based on liquidity pool depth. All data is before 2025-03-07 (V1 cutoff) and is static.
       Since this model is incremental, historical unstaking_fees rows are preserved in the table
       from the initial full refresh. Incremental runs only compute new v1_commissions data.
       If this table is ever fully refreshed, the unstaking_fees logic below will backfill correctly.
    2. fees_native: Commission fees from delayed unstake claim rewards (orderUnstake → claim flow).

    To rebuild unstaking_fees from scratch, run with --full-refresh.
#}

{% if is_incremental() %}

{# Incremental mode: only process new orderUnstake/claim events for v1_commissions #}
with marinade_events as (
    select
        block_timestamp
        , tx_id
        , event_type
        , signers
        , decoded_args
        , decoded_accounts
    from {{ source('SOLANA_FLIPSIDE', 'ez_events_decoded') }}
    where
        program_id = 'MarBmsSgKXdrN1egZf5sqe1TMai9K1rChYNDJgjq7aD'
        and succeeded = true
        and event_type in ('orderUnstake', 'claim')
        and date(block_timestamp) > (select max(date) from {{ this }})
)

, marinade_unstake_txns as (
    select
        block_timestamp
        , tx_id
        , signers[0]::string as burn_sol_authority
        , signers[1]::string as ticket_account
        , decoded_args:msolAmount / 1e9 as msol_burn_native
    from marinade_events
    where event_type = 'orderUnstake'
)

, marinade_claims_txns as (
    select
        me.block_timestamp
        , me.tx_id
        , me.signers[0]::string as to_address
        , sol_transfers.amount as claim_sol_native
        , me.decoded_accounts[2]:pubkey::string as ticket_account
    from marinade_events me
    left join {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }} sol_transfers
        on me.tx_id = sol_transfers.tx_id
        and sol_transfers.mint = 'So11111111111111111111111111111111111111111'
        -- Marinade reserve address: source of all claim payouts
        and sol_transfers.tx_from = 'Du3Ysj1wKbxPKkuPPnvzQLQh8oMSVifs3jGZjJWXFmHN'
        and date(sol_transfers.block_timestamp) > (select max(date) from {{ this }})
    where me.event_type = 'claim'
)

, combined_txns as (
    select
        u.tx_id
        , u.block_timestamp
        , u.msol_burn_native
        , c.claim_sol_native
        , u.burn_sol_authority
        , (c.claim_sol_native - u.msol_burn_native) as net_claim_native
        , (c.claim_sol_native - u.msol_burn_native) * 0.0042 as fees_native
    from marinade_unstake_txns u
    join marinade_claims_txns c
        on u.ticket_account = c.ticket_account
    where (c.claim_sol_native - u.msol_burn_native) > 0
)

select
    date(block_timestamp) as date
    , 0 as unstaking_fees
    , sum(fees_native) as fees_native
from combined_txns
group by date(block_timestamp)

{% else %}

{# Full refresh: backfill both unstaking_fees and v1_commissions from scratch #}
with marinade_events as (
    select
        block_timestamp
        , tx_id
        , event_type
        , signers
        , decoded_args
        , decoded_accounts
    from {{ source('SOLANA_FLIPSIDE', 'ez_events_decoded') }}
    where
        program_id = 'MarBmsSgKXdrN1egZf5sqe1TMai9K1rChYNDJgjq7aD'
        and succeeded = true
        and event_type in ('orderUnstake', 'claim')
)

, marinade_unstake_txns as (
    select
        block_timestamp
        , tx_id
        , signers[0]::string as burn_sol_authority
        , signers[1]::string as ticket_account
        , decoded_args:msolAmount / 1e9 as msol_burn_native
    from marinade_events
    where event_type = 'orderUnstake'
)

, marinade_claims_txns as (
    select
        me.block_timestamp
        , me.tx_id
        , me.signers[0]::string as to_address
        , sol_transfers.amount as claim_sol_native
        , me.decoded_accounts[2]:pubkey::string as ticket_account
    from marinade_events me
    left join {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }} sol_transfers
        on me.tx_id = sol_transfers.tx_id
        and sol_transfers.mint = 'So11111111111111111111111111111111111111111'
        -- Marinade reserve address: source of all claim payouts
        and sol_transfers.tx_from = 'Du3Ysj1wKbxPKkuPPnvzQLQh8oMSVifs3jGZjJWXFmHN'
    where me.event_type = 'claim'
)

, combined_txns as (
    select
        u.tx_id
        , u.block_timestamp
        , u.msol_burn_native
        , c.claim_sol_native
        , u.burn_sol_authority
        , (c.claim_sol_native - u.msol_burn_native) as net_claim_native
        , (c.claim_sol_native - u.msol_burn_native) * 0.0042 as fees_native
    from marinade_unstake_txns u
    join marinade_claims_txns c
        on u.ticket_account = c.ticket_account
    where (c.claim_sol_native - u.msol_burn_native) > 0
)

, v1_commissions as (
    select
        date(block_timestamp) as date
        , sum(fees_native) as fees_native
    from combined_txns
    group by date(block_timestamp)
)

, v1_unstake_fees as (
    select
        date(block_timestamp) as date
        , sum(decoded_args:msolAmount::numeric / 1e9) as msol_native
    from {{ source('SOLANA_FLIPSIDE', 'ez_events_decoded') }}
    where
        program_id = 'MarBmsSgKXdrN1egZf5sqe1TMai9K1rChYNDJgjq7aD'
        and event_type = 'liquidUnstake'
        and succeeded = true
        and date(block_timestamp) < '2025-03-07'
    group by date(block_timestamp)
)

, v1_liquidity_pool as (
    select
        date(block_timestamp) as date,
        sum(case when action_type = 'deposit' then token_b_amount
                else 0
            end
        ) -
        sum(case  when action_type = 'withdraw' then token_b_amount
                else 0
            end
        ) as net_liquidity
    from {{ source('SOLANA_FLIPSIDE_MARINADE', 'ez_liquidity_pool_actions') }}
    where pool_address in ('EGyhb2uLAsRUbRx9dNFBjMVYnFaASWMvD6RE1aEf2LxL' -- Raydium (mSOL-WSOL) Market
                            , 'B89LeajR1xkMd2JmrESB5c6VRwLpm24miPE7JTvFkTqa' -- Raydium (MNDE-WSOL) Market
                            , 'B1BbVGNjkt98FQZBhe26auV8fGMqwt6s4VRm6iwNJXvD' -- Meteora (mSOL-WSOL) Market
                            , 'AgJLUgJRMvWqGbDXsMxbCb6m1gYrqt2PAfQrLAi3H6XT' -- Meteora (MNDE-WSOL) Market
                            , '4kpvTZLvNvUknsovSTrjUacwLUrwYbvZVaNUeDFg9GBK' -- Meteora (mSOL-WSOL) Market
                            , '7VbZgGnf3xYnQ6Vejh5to4fm83vrbt1Sy9qVPbv9V6qu') -- Meteora (mSOL-SOL) Market
    and date(block_timestamp) < '2025-03-07'
    group by date
)
, v1_liquidity_pool_cumulative as (
    select
        date
        , sum(net_liquidity) over (order by date) as total_liquidity
    from v1_liquidity_pool
)
, date_spine as (
    select
        date
    from
        pc_dbt_db.prod.dim_date_spine
    where date between (select min(date) from v1_liquidity_pool_cumulative) and to_date(sysdate())
)
, all_dates as (
    select
        ds.date,
        coalesce(last_value(tb.total_liquidity IGNORE NULLS) over (
            order by ds.date rows between unbounded preceding and current row
        ), 0) AS total_liquidity
    from
        date_spine ds
    left join
        v1_liquidity_pool_cumulative tb on date(ds.date) = date(tb.date)
    where ds.date < '2025-03-07'
    order by
        ds.date
)
, unstaking_fees_calculation as (
    select
        c.date
        , c.total_liquidity as amount_after
            , case
                when c.total_liquidity > 106000 then 0.001
                when c.date < '2022-12-10' then 0.03 - (0.03 - 0.001) * (c.total_liquidity / 106000)
                else 0.09 - (0.09 - 0.001) * (c.total_liquidity / 106000)
            end as
            unstake_fee_percentage
        , uf.msol_native * (
            case
                -- Cap fee at 0.3% or 0.1% if total_liquidity > 106,000
                when c.total_liquidity > 100000 and c.date < '2023-01-27' then 0.003
                when c.total_liquidity > 150000 and c.date >= '2023-01-27' and c.date < '2023-07-27' then 0.003
                when c.total_liquidity > 106000 and c.date >= '2023-07-27' and c.date <= '2025-03-07' then 0.001

                -- Before Jan 27, 2023 → 3% → 0.3%
                when c.date < '2023-01-27' then
                    greatest(0.003, 0.03 - (0.03 - 0.003) * (c.total_liquidity / 100000))

                -- Jan 28 to July 26, 2023 → 9% → 0.3%
                when c.date >= '2023-01-27' and c.date < '2023-07-27' then
                    greatest(0.003, 0.09 - (0.09 - 0.003) * (c.total_liquidity / 150000))

                -- July 27, 2023 to Mar 7, 2025 → 9% → 0.1%
                when c.date >= '2023-07-27' and c.date <= '2025-03-07' then
                    greatest(0.001, 0.09 - (0.09 - 0.001) * (c.total_liquidity / 106000))

                -- Default fallback (can return 0 or NULL based on your preference)
                else 0
            end
        ) AS unstaking_fees
    from all_dates c
    left join v1_unstake_fees uf using (date)
)
, v1_fees as (
    select
        date
        , coalesce(unstaking_fees, 0) as unstaking_fees
        , coalesce(fees_native, 0) as fees_native
    from unstaking_fees_calculation
    left join v1_commissions using (date)
)
select
    date
    , unstaking_fees
    , fees_native
from v1_fees
order by date desc

{% endif %}
