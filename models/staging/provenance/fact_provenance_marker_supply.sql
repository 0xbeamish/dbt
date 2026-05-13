{{ config(
    materialized="incremental",
    snowflake_warehouse=var('provenance_warehouse', 'NEXTGEN_PROVENANCE_MEDIUM'),
    unique_key=["transaction_hash", "event_index"]
) }}

-- Provenance x/marker supply deltas. Captures EventMarkerMint and
-- EventMarkerBurn for any denom registered in fact_provenance_stablecoin_contracts.
-- supply_delta_raw is positive for mints, negative for burns; cumulative sum
-- per denom gives true circulating supply.

with stablecoin_contracts as (
    select lower(contract_address) as denom_lower, num_decimals
    from {{ ref('fact_provenance_stablecoin_contracts') }}
)

, marker_events as (
    select
        e.block_timestamp
        , e.block_number
        , e.transaction_hash
        , e.event_index
        , e.event_type
        , e.attributes
    from {{ source('GOLD_PROVENANCE', 'FACT_EVENTS') }} e
    where e.event_type in (
        'provenance.marker.v1.EventMarkerMint'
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

, kv as (
    select
        block_timestamp
        , block_number
        , transaction_hash
        , event_index
        , event_type
        , object_agg(
            attr.value:key::string,
            coalesce(try_parse_json(attr.value:value::string), attr.value:value::variant)
        ) as kv
    from marker_events, lateral flatten(input => attributes) attr
    group by 1, 2, 3, 4, 5
)

select
    k.block_timestamp
    , k.block_number
    , k.transaction_hash
    , k.event_index
    , k.event_type
    , kv:denom::string                          as contract_address
    , kv:administrator::string                  as administrator
    , kv:amount::string::number                 as amount_raw
    , c.num_decimals
    , kv:amount::string::number / pow(10, c.num_decimals) as amount_native
    , case
        when k.event_type = 'provenance.marker.v1.EventMarkerMint' then kv:amount::string::number
        when k.event_type = 'provenance.marker.v1.EventMarkerBurn' then -1 * kv:amount::string::number
      end                                       as supply_delta_raw
from kv k
inner join stablecoin_contracts c
    on lower(kv:denom::string) = c.denom_lower
