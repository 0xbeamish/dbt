{{ config(materialized="table", snowflake_warehouse="HYPERLIQUID") }}

-- Live HYPE balances (spot + delegated stake) for protocol-owned wallets
-- that ez_hyperliquid_metrics treats as non-outstanding.
--
-- Cutover note: from 2026-04-25 onward, this model is the source of
-- truth for foundation wallet balances. It replaces the prior
-- genesis.userBalances snapshot approach, which missed staking rewards
-- accrued to foundation wallets and stale HIP-2 drawdowns (off by
-- ~60-200K HYPE vs. live). Historical dates (< 2026-04-25) continue to
-- use the genesis fallback inside fact_hyperliquid_supply_data.
--
-- Sourced from Hyperliquid /info:
--   - spotClearinghouseState  -> spot HYPE
--   - delegatorSummary        -> delegated + undelegated + pending

with extracted as (
    select
        date(extraction_date) as date
        , f.value:address::string as address
        , f.value:label::string as label
        , f.value:spot_hype::float as spot_hype
        , f.value:staked_hype::float as staked_hype
        , f.value:total_hype::float as total_hype
    from {{ source('PROD_LANDING', 'raw_hyperliquid_foundation_balances') }} t
    , lateral flatten(input => parse_json(t.source_json)) f
)

, latest_per_day as (
    select
        date
        , address
        , max_by(label, date) as label
        , max_by(spot_hype, date) as spot_hype
        , max_by(staked_hype, date) as staked_hype
        , max_by(total_hype, date) as total_hype
    from extracted
    group by date, address
)

select
    date
    , lower(address) as address
    , label
    , spot_hype
    , staked_hype
    , total_hype
from latest_per_day
