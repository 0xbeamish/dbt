{{ config(
    snowflake_warehouse=var('provenance_warehouse', 'NEXTGEN_PROVENANCE_MEDIUM'),
    materialized="incremental",
    unique_key=["block_timestamp", "block_number", "contract_address", "address", "event_index"],
    incremental_predicates=["DBT_INTERNAL_DEST.address_prefix = DBT_INTERNAL_SOURCE.address_prefix"]
) }}

-- Per-address running balance per marker, one row per credit/debit event
-- (event-precise). Distinct from fact_provenance_stablecoin_balances which
-- forward-fills the same data into per-day snapshots for time-series consumers.
--
-- Inlined instead of using the shared evm_address_balances macro because the
-- macro's window function orders by `block_number` only, with no tiebreaker
-- for events sharing the same block. Cosmos marker-module flows routinely
-- emit 3-4 coin_spent/coin_received events for one address inside a single
-- block (mint distribution: escrow -> hot_wallet -> user; burn redemption:
-- user -> escrow -> burner -> destruction). Without an event_index
-- tiebreaker, the cumulative sum dips transiently negative when a debit is
-- processed before its matching credit at the same block_number. This
-- inlined version adds the tiebreaker so the running balance is monotonically
-- accurate at every event boundary.
--
-- Scope note: the "address" prefix is aspirational. Bound to the markers
-- registered in fact_provenance_stablecoin_contracts via the credits/debits
-- upstream chain. Naming follows the EVM convention (fact_<chain>_address_balances)
-- so the stablecoin_balances macro hardcodes this ref path.

with
credit_and_debit as (
    select
        block_timestamp
        , block_number
        , transaction_hash
        , contract_address
        , address
        , event_index
        , credit_raw as flow_raw
        , credit_native as flow_native
    from {{ ref("fact_provenance_address_credits") }}
    {% if is_incremental() %}
        where block_timestamp > (select max(block_timestamp) from {{ this }})
    {% endif %}
    union all
    select
        block_timestamp
        , block_number
        , transaction_hash
        , contract_address
        , address
        , event_index
        , debit_raw as flow_raw
        , debit_native as flow_native
    from {{ ref("fact_provenance_address_debits") }}
    {% if is_incremental() %}
        where block_timestamp > (select max(block_timestamp) from {{ this }})
    {% endif %}
)

, credit_and_debit_and_latest_balances as (
    select
        block_timestamp
        , block_number
        , transaction_hash
        , contract_address
        , address
        , event_index
        , flow_raw
        , flow_native
    from credit_and_debit
    {% if is_incremental() %}
        union all
        -- On incremental runs, fold each address's last known balance back
        -- into the flow stream so the running sum picks up where it left off.
        -- event_index = -1 sorts before any real event_index (0+) in the same
        -- block so the carryover state is applied first.
        select
            max(this.block_timestamp) as block_timestamp
            , max(this.block_number) as block_number
            , null::string as transaction_hash
            , this.contract_address
            , this.address
            , -1 as event_index
            , max_by(this.balance_raw, this.block_timestamp) as flow_raw
            , max_by(this.balance_native, this.block_timestamp) as flow_native
        from {{ this }} as this
        where exists (
            select 1 from credit_and_debit cd where cd.address = this.address
        )
        group by this.address, this.contract_address
    {% endif %}
)

-- Provenance exchange-module hold accounts -- they hold tokens locked in
-- pending on-chain exchange orders. Their YLDS flows fire EventHoldAdded /
-- EventHoldReleased / EventFundsCommitted events that this pipeline doesn't
-- parse (those events have their own attribute schema and would double-count
-- with the bank coin_spent we already capture if naively unioned). The
-- accounts are not real holders -- they're transient escrow for in-flight
-- orders. Filter them from per-address balance output so the table only
-- contains addresses with complete flow capture.
, exchange_module_accounts as (
    select column1 as address from values
        ('pb10yzuaqqjsf4pwv6wkp87dqka0scrcgf92k92j6qkz9msc6qyzt3qqgl7e4'),
        ('pb1m3pqdkc4k7ja7jk9c7vrmzcvxnthl0j8swhg8adzsdw0tvkjxkyqt5pnhk')
)

select
    block_timestamp
    , block_number
    , transaction_hash
    , contract_address
    , address
    , event_index
    -- The (block_number, event_index) tiebreaker is the whole point of this
    -- inlining: events at the same block process in their on-chain emission
    -- order, so the running sum never goes negative mid-block.
    , sum(flow_raw) over (
        partition by contract_address, address
        order by block_number, event_index
        rows between unbounded preceding and current row
    ) as balance_raw
    , sum(flow_native) over (
        partition by contract_address, address
        order by block_number, event_index
        rows between unbounded preceding and current row
    ) as balance_native
    , left(address, 5) as address_prefix
from credit_and_debit_and_latest_balances
where address not in (select address from exchange_module_accounts)
