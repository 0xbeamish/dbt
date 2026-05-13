{{ config(
    snowflake_warehouse=var('provenance_warehouse', 'NEXTGEN_PROVENANCE_MEDIUM'),
    materialized="incremental",
    unique_key=["transaction_hash", "event_index", "trace_index"]
) }}

-- Scope note: the "address" prefix is aspirational. This model only contains
-- debits for markers registered in fact_provenance_stablecoin_contracts
-- (today: YLDS) via the EXISTS prefilter in the macro. The naming follows
-- the EVM convention (fact_<chain>_address_debits) so the downstream
-- stablecoin_balances macro finds it at the expected ref path.
--
-- Reads cosmos `coin_spent` events directly from GOLD.PROVENANCE.FACT_EVENTS
-- -- NOT derived from fact_provenance_stablecoin_transfers. coin_spent is
-- the canonical per-address debit primitive in cosmos; it covers every coin
-- movement including the bank `burn` step that destroys coin without a
-- counterpart transfer event.
--
-- Multi-denom handling: cosmos `Coins` is a list, so a single event's
-- `amount` field can be a comma-separated string like
-- "4401201nbtc.figure.se,34408118528324uylds.fcc" (common in exchange
-- settlements where multiple denoms move atomically). We SPLIT on
-- comma and FLATTEN so each (amount, denom) pair becomes its own row.
-- The INNER JOIN to stablecoin_contracts then keeps only tracked denoms.
--
-- Debits stored as negative for direct cumulative-sum compatibility
-- with evm_address_balances (which sums credit_raw + debit_raw into
-- a running balance).
with stablecoin_contracts as (
    select
        lower(contract_address) as denom_lower
        , contract_address
        , num_decimals
    from {{ ref('fact_provenance_stablecoin_contracts') }}
)

, raw_events as (
    select
        e.block_timestamp
        , e.block_number
        , e.transaction_hash
        , e.transaction_index
        , e.event_index
        , e.attributes
    from {{ source('GOLD_PROVENANCE', 'FACT_EVENTS') }} e
    where e.event_type = 'coin_spent'
      and e.tx_succeeded
      and exists (
          select 1 from stablecoin_contracts c
          where contains(lower(to_varchar(e.attributes)), c.denom_lower)
      )
    {% if is_incremental() %}
        and e.block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
    {% endif %}
)

, kv as (
    select
        block_timestamp
        , block_number
        , transaction_hash
        , transaction_index
        , event_index
        , object_agg(
            attr.value:key::string,
            coalesce(try_parse_json(attr.value:value::string), attr.value:value::variant)
        ) as kv
    from raw_events, lateral flatten(input => attributes) attr
    group by 1, 2, 3, 4, 5
)

-- Explode multi-denom amounts. After this CTE, every row represents
-- exactly one (event_index, denom) coin movement.
, exploded as (
    select
        k.block_timestamp
        , k.block_number
        , k.transaction_hash
        , k.event_index
        , kv:spender::string                                    as address
        , regexp_substr(coin.value::string, '^[0-9]+')::number  as amount_raw
        , regexp_replace(coin.value::string, '^[0-9]+', '')     as denom
    from kv k,
         lateral flatten(input => split(kv:amount::string, ',')) coin
)

select
    e.block_timestamp
    , e.block_number
    , e.transaction_hash
    , e.address
    , c.contract_address
    , e.event_index
    , -1 as trace_index
    , -1 * e.amount_raw                                           as debit_raw
    , -1 * e.amount_raw / pow(10, c.num_decimals)                 as debit_native
from exploded e
inner join stablecoin_contracts c
    on lower(e.denom) = c.denom_lower
where e.amount_raw is not null and e.amount_raw > 0
