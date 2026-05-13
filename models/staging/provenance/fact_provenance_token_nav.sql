{{ config(
    materialized="incremental",
    snowflake_warehouse=var('provenance_warehouse', 'NEXTGEN_PROVENANCE_MEDIUM'),
    unique_key=["transaction_hash", "event_index"]
) }}

-- Provenance EventSetNetAssetValue parser.
--
-- What this table captures: the on-chain NAV (net asset value) publish
-- stream for tracked markers. Each row records the price Figure (or the
-- marker's NAV authority) wrote on-chain at a given block.
--
-- What it does NOT capture: off-chain yield distribution. Despite YLDS's
-- positioning as a "yield-bearing" stablecoin, the on-chain NAV stream
-- has been a flat $1.00 across all observations since marker activation
-- (Feb 2025). If Figure distributes yield to holders, it does so via
-- mechanisms invisible to this table -- likely off-chain USD credits or
-- periodic mint distributions. Verified empirically: 16,658 NAV publishes
-- for uylds.fcc, MIN=MAX=AVG=1.0 across three USD-pegged quote markers.
--
-- This model is still load-bearing because it is the only on-chain price
-- source for YLDS (coingecko_id is null; KYC-gated restricted markers do
-- not list on third-party oracles). It validates the $1 peg empirically
-- rather than assuming it -- if Figure ever deviates the marker, this is
-- the canary.
--
-- Note on Sonarx: SONARX_PROVENANCE.PROVENANCE_SHARE.PRICED_TRANSFERS
-- exposes USD_VALUE and VALUE columns, but as of 2026-05 those columns
-- are null for every Provenance marker. Sonarx ships the schema but no
-- actual pricing. Even once they do, the on-chain NAV publish is the
-- authoritative source.
--
-- Each EventSetNetAssetValue carries:
--   denom    -> the marker being valued (e.g. uylds.fcc)
--   volume   -> base units of the marker valued (raw, in marker decimals)
--   price    -> total quote amount formatted as <raw><quote_denom>
--               (e.g. "274830000uusdc.figure.se" = 274.83 USDC for the volume)
--   source   -> which market published (e.g. "x/exchange market 1")
--
-- nav_price_usd is populated when the quote denom is one of Figure's
-- 6-decimal USD-pegged markers (uusdc.figure.se, uusdt.figure.se,
-- uusd.trading). When the quote is something else, raw components are
-- exposed and nav_price_usd is left null. These USD-pegged markers are
-- themselves trust assumptions about Figure as issuer; on-chain data
-- cannot verify their 1:1 redemption mechanic.
--
-- Filtered to denoms registered in fact_provenance_stablecoin_contracts
-- so we only price assets the pipeline tracks (EventSetNetAssetValue
-- also fires for OTHER markers that quote *against* a tracked marker --
-- those rows have a denom we don't track and are dropped by the join).

with stablecoin_contracts as (
    select lower(contract_address) as denom_lower, num_decimals
    from {{ ref('fact_provenance_stablecoin_contracts') }}
)

, nav_events as (
    -- NAV events also fire for other markers that are *quoted in* a tracked
    -- denom (e.g. nfgrd priced in uylds.fcc). We keep those out via the
    -- post-flatten denom join, but the bronze prefilter only narrows by
    -- presence of any tracked denom anywhere in the attributes blob.
    select
        e.block_timestamp
        , e.block_number
        , e.transaction_hash
        , e.event_index
        , e.attributes
    from {{ source('GOLD_PROVENANCE', 'FACT_EVENTS') }} e
    where e.event_type = 'provenance.marker.v1.EventSetNetAssetValue'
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
        , object_agg(
            attr.value:key::string,
            coalesce(try_parse_json(attr.value:value::string), attr.value:value::variant)
        ) as kv
    from nav_events, lateral flatten(input => attributes) attr
    group by 1, 2, 3, 4
)

, parsed as (
    select
        block_timestamp
        , block_number
        , transaction_hash
        , event_index
        , kv:denom::string                                            as contract_address
        , kv:source::string                                           as source
        , kv:volume::string::number                                   as volume_raw
        , kv:price::string                                            as price_str
        , regexp_substr(kv:price::string, '^[0-9]+')::number          as price_amount_raw
        , regexp_replace(kv:price::string, '^[0-9]+', '')             as quote_denom
    from kv
)

select
    p.block_timestamp
    , p.block_number
    , p.transaction_hash
    , p.event_index
    , p.contract_address
    , c.num_decimals
    , p.source
    , p.volume_raw
    , p.volume_raw / pow(10, c.num_decimals)                          as volume_native
    , p.price_amount_raw
    , p.quote_denom
    , case
        -- Figure issues uusdc.figure.se, uusdt.figure.se, and uusd.trading
        -- as 6-decimal USD-pegged markers on Provenance. Treat them as $1
        -- references. Trust assumption about Figure as issuer.
        when p.quote_denom in ('uusdc.figure.se', 'uusdt.figure.se', 'uusd.trading')
            then (p.price_amount_raw / pow(10, 6))
                 / nullif(p.volume_raw / pow(10, c.num_decimals), 0)
      end                                                             as nav_price_usd
from parsed p
inner join stablecoin_contracts c
    on lower(p.contract_address) = c.denom_lower
