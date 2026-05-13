{{ config(
    materialized="incremental",
    snowflake_warehouse=var('provenance_warehouse', 'NEXTGEN_PROVENANCE_MEDIUM'),
    unique_key=["transaction_hash", "event_index"]
) }}

-- Provenance Blockchain (Cosmos x/marker) stablecoin transfers.
--
-- Sources three event_types from GOLD.PROVENANCE.FACT_EVENTS:
--   1. bank.send `transfer`        -> the canonical "coin moved from A to B"
--                                      event for end-user-initiated MsgSends
--                                      (not all coin movements emit this --
--                                      module-to-account moves use a different
--                                      bank code path that emits only
--                                      coin_spent/coin_received)
--   2. EventMarkerMint             -> synthetic transfer: marker_void -> escrow
--                                      (marker module credits its own escrow)
--   3. EventMarkerBurn             -> synthetic transfer: escrow -> marker_void
--                                      (marker module debits its own escrow)
--
-- The synthetic mint/burn rows correctly attribute supply changes to the
-- marker module's ESCROW ACCOUNT (deterministic from denom -- stored in
-- fact_provenance_stablecoin_contracts.escrow_address). The `administrator`
-- field on EventMarkerMint/Burn is who *authorized* the change, not who
-- *received/sent* the tokens; attributing to administrator (as an earlier
-- version did) leaves intermediary routing wallets with phantom imbalances
-- because the marker mechanics route through addresses that this parser
-- doesn't see emit a bank `transfer` event.
--
-- transfer_volume classification per row:
--   * is_mint = (from_address = 'marker_void')            -> excluded
--   * is_burn = (to_address = 'marker_void')              -> excluded
--   * is_marker_internal = (escrow on either side)        -> excluded
--                          (these are mechanical routing legs of mint/burn
--                           flows, not real peer-to-peer activity)
--   * otherwise                                            -> counted
--
-- For correct per-address balance reconstruction, do NOT roll up flows from
-- this table -- use fact_provenance_address_credits/debits instead, which read
-- coin_spent/coin_received primitives directly. This table answers "what was
-- the real economic transfer activity?", credits/debits answer "what does
-- address X's balance ledger look like?".

with stablecoin_contracts as (
    select
        lower(contract_address) as denom_lower
        , contract_address
        , symbol
        , num_decimals
        , escrow_address
    from {{ ref('fact_provenance_stablecoin_contracts') }}
)

, raw_events as (
    select
        e.block_timestamp
        , e.block_number
        , e.transaction_hash
        , e.transaction_index
        , e.event_index
        , e.event_type
        , e.attributes
    from {{ source('GOLD_PROVENANCE', 'FACT_EVENTS') }} e
    where e.event_type in (
        'transfer'
      , 'provenance.marker.v1.EventMarkerMint'
      , 'provenance.marker.v1.EventMarkerBurn'
    )
    and e.tx_succeeded
    and exists (
        select 1 from stablecoin_contracts c
        where contains(lower(to_varchar(e.attributes)), c.denom_lower)
    )
    {% if is_incremental() %}
        and e.block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
    {% endif %}
)

, transfer_kv as (
    select
        block_timestamp
        , block_number
        , transaction_hash
        , transaction_index
        , event_index
        , event_type
        , object_agg(
            attr.value:key::string,
            coalesce(try_parse_json(attr.value:value::string), attr.value:value::variant)
        ) as kv
    from raw_events, lateral flatten(input => attributes) attr
    group by 1, 2, 3, 4, 5, 6
)

-- Bank transfers carry the full sender/recipient/amount in plain text.
-- The amount field can be multi-denom: cosmos `Coins` is a list, formatted
-- as comma-separated "<digits><denom>" components, e.g.
-- "4401201nbtc.figure.se,34408118528324uylds.fcc" (common in x/exchange
-- settlements). SPLIT on comma + LATERAL FLATTEN to emit one row per
-- (event_index, denom) coin component.
, bank_transfers as (
    select
        t.block_timestamp
        , t.block_number
        , t.transaction_hash
        , t.transaction_index
        , t.event_index
        , kv:sender::string                                            as from_address
        , kv:recipient::string                                         as to_address
        , regexp_substr(coin.value::string, '^[0-9]+')::number         as amount_raw
        , regexp_replace(coin.value::string, '^[0-9]+', '')            as denom
    from transfer_kv t,
         lateral flatten(input => split(kv:amount::string, ',')) coin
    where event_type = 'transfer'
)

-- EventMarkerMint: synthetic transfer marker_void -> escrow.
-- The `administrator` field is the authorizer, not the recipient. Tokens
-- materialize in the marker module's own escrow account.
, mint_events as (
    select
        t.block_timestamp
        , t.block_number
        , t.transaction_hash
        , t.transaction_index
        , t.event_index
        , 'marker_void'::string         as from_address
        , c.escrow_address              as to_address
        , kv:amount::string::number     as amount_raw
        , kv:denom::string              as denom
    from transfer_kv t
    inner join stablecoin_contracts c
        on lower(kv:denom::string) = c.denom_lower
    where t.event_type = 'provenance.marker.v1.EventMarkerMint'
)

-- EventMarkerBurn: synthetic transfer escrow -> marker_void.
, burn_events as (
    select
        t.block_timestamp
        , t.block_number
        , t.transaction_hash
        , t.transaction_index
        , t.event_index
        , c.escrow_address              as from_address
        , 'marker_void'::string         as to_address
        , kv:amount::string::number     as amount_raw
        , kv:denom::string              as denom
    from transfer_kv t
    inner join stablecoin_contracts c
        on lower(kv:denom::string) = c.denom_lower
    where t.event_type = 'provenance.marker.v1.EventMarkerBurn'
)

, all_transfers as (
    select * from bank_transfers
    union all
    select * from mint_events
    union all
    select * from burn_events
)

select
    t.block_timestamp
    , t.block_timestamp::date                            as date
    , t.block_number
    , t.transaction_hash
    , t.transaction_hash                                 as tx_hash
    , t.transaction_index
    , t.event_index
    , t.event_index                                      as index
    , c.contract_address
    , c.symbol
    , t.from_address
    , t.to_address
    , t.from_address = 'marker_void'                     as is_mint
    , t.to_address = 'marker_void'                       as is_burn
    , (t.from_address = c.escrow_address or t.to_address = c.escrow_address)
        and t.from_address != 'marker_void'
        and t.to_address != 'marker_void'                as is_marker_internal
    , t.amount_raw
    , t.amount_raw / pow(10, c.num_decimals)             as amount_native
    , t.amount_raw / pow(10, c.num_decimals)             as amount
    , case
        when t.from_address = 'marker_void' then t.amount_raw / pow(10, c.num_decimals)
        when t.to_address = 'marker_void'   then -1 * t.amount_raw / pow(10, c.num_decimals)
        else 0
      end                                                as inflow
    -- Real peer-to-peer activity only. Mint synthetics, burn synthetics, and
    -- bank transfers where the marker escrow is on either side (mint payout
    -- legs / redemption deposit legs) are mechanical movements that don't
    -- represent two real holders exchanging value.
    , case
        when t.from_address = 'marker_void' then 0
        when t.to_address = 'marker_void' then 0
        when t.from_address = c.escrow_address or t.to_address = c.escrow_address then 0
        else t.amount_raw / pow(10, c.num_decimals)
      end                                                as transfer_volume
    , null::float                                        as price
    , sysdate()                                          as created_on
    , sysdate()                                          as modified_on
from all_transfers t
inner join stablecoin_contracts c
    on lower(t.denom) = c.denom_lower
where t.amount_raw is not null
  and t.amount_raw > 0
