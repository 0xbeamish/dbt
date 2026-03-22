{{
    config(
        materialized="incremental",
        unique_key=["vault_address", "date"],
        incremental_strategy="merge",
        snowflake_warehouse="MORPHO"
    )
}}

{#
    On-chain AUM: UpdateLastTotalAssets events from Flipside raw event logs + API fallback.
    Forward-fills AUM to eliminate day-to-day gaps for inactive vaults.

    Incremental strategy:
    - Full refresh: scans all historical event logs and prices
    - Incremental: scans only last 3 days of events/prices, forward-fills from existing table

    UpdateLastTotalAssets(uint256) topic0 = 0x15c027cc4fd826d986cad358803439f7326d3aa4ed969ff90dbee4bc150f68e9
#}

{% set update_last_total_assets_topic = '0x15c027cc4fd826d986cad358803439f7326d3aa4ed969ff90dbee4bc150f68e9' %}

{% set chains = [
    {'key': 'ethereum', 'source_schema': 'ETHEREUM_FLIPSIDE'},
    {'key': 'base', 'source_schema': 'BASE_FLIPSIDE'},
    {'key': 'arbitrum', 'source_schema': 'ARBITRUM_FLIPSIDE'},
    {'key': 'polygon', 'source_schema': 'POLYGON_FLIPSIDE'},
    {'key': 'optimism', 'source_schema': 'OPTIMISM_FLIPSIDE'},
] %}

{% set price_chains = [
    {'key': 'ethereum', 'source_schema': 'ETHEREUM_FLIPSIDE_PRICE'},
    {'key': 'base', 'source_schema': 'BASE_FLIPSIDE_PRICE'},
    {'key': 'arbitrum', 'source_schema': 'ARBITRUM_FLIPSIDE_PRICE'},
    {'key': 'polygon', 'source_schema': 'POLYGON_FLIPSIDE_PRICE'},
    {'key': 'optimism', 'source_schema': 'OPTIMISM_FLIPSIDE_PRICE'},
] %}

with vault_registry as (
    select * from {{ ref("fact_morpho_vault_registry") }}
)

-- ============================================================
-- On-chain AUM: UpdateLastTotalAssets events from Flipside raw event logs
-- Uses fact_event_logs (raw topics) to capture ALL MetaMorpho vaults,
-- not just the subset that Flipside has decoded ABIs for.
-- topic0 = keccak256("UpdateLastTotalAssets(uint256)")
-- ============================================================

, onchain_events as (
    {% for chain in chains %}
    select
        lower(contract_address) as vault_address,
        block_timestamp,
        block_timestamp::date as date,
        case
            when ltrim(substr(data, 3, 64), '0') = '' then 0
            else try_to_number(ltrim(substr(data, 3, 64), '0'), rpad('', length(ltrim(substr(data, 3, 64), '0')), 'X'))
        end as updated_total_assets,
        '{{ chain.key }}' as chain_key
    from {{ source(chain.source_schema, 'fact_event_logs') }}
    where topics[0]::string = '{{ update_last_total_assets_topic }}'
    {% if is_incremental() %}
        and block_timestamp >= dateadd('day', -3, current_date)
    {% endif %}
    {% if not loop.last %}union all{% endif %}
    {% endfor %}
)

-- Last event per vault per day (only for known vaults)
, daily_onchain_aum_raw as (
    select
        o.vault_address,
        o.date,
        o.chain_key,
        o.updated_total_assets
    from onchain_events o
    inner join vault_registry v
        on o.vault_address = v.vault_address
        and o.chain_key = v.flipside_chain_key
    qualify row_number() over (
        partition by o.vault_address, o.date
        order by o.block_timestamp desc
    ) = 1
)

-- ============================================================
-- Token prices from Flipside (daily close = last hourly price)
-- ============================================================

, daily_prices as (
    {% for chain in price_chains %}
    select
        lower(token_address) as token_address,
        hour::date as date,
        '{{ chain.key }}' as chain_key,
        price
    from {{ source(chain.source_schema, 'ez_prices_hourly') }}
    {% if is_incremental() %}
    where hour >= dateadd('day', -3, current_date)
    {% endif %}
    qualify row_number() over (
        partition by lower(token_address), hour::date
        order by hour desc
    ) = 1
    {% if not loop.last %}union all{% endif %}
    {% endfor %}
)

-- ============================================================
-- On-chain AUM converted to USD
-- ============================================================

, onchain_aum_usd as (
    select
        a.vault_address,
        a.date,
        a.updated_total_assets / pow(10, v.asset_decimals) * coalesce(p.price, 0) as total_assets_usd
    from daily_onchain_aum_raw a
    inner join vault_registry v
        on a.vault_address = v.vault_address
        and a.chain_key = v.flipside_chain_key
    left join daily_prices p
        on v.asset_address = p.token_address
        and a.date = p.date
        and a.chain_key = p.chain_key
)

-- ============================================================
-- API AUM fallback for chains without Flipside decoded events
-- ============================================================

, api_aum_fallback as (
    select
        v.vault_address,
        to_timestamp(TRY_TO_NUMBER(aum_point.value:x::string))::date as date,
        TRY_TO_DOUBLE(aum_point.value:y::string) as total_assets_usd
    from vault_registry v,
        lateral flatten(input => v.vault_obj:historicalState:totalAssetsUsd) as aum_point
    where v.flipside_chain_key is null
    {% if is_incremental() %}
        and to_timestamp(TRY_TO_NUMBER(aum_point.value:x::string))::date >= dateadd('day', -3, current_date)
    {% endif %}
)

-- ============================================================
-- Combined raw AUM observations (sparse — not every vault has data every day)
-- ============================================================

, raw_aum_observations as (
    select vault_address, date, total_assets_usd
    from (
        select vault_address, date, total_assets_usd
        from onchain_aum_usd
        union all
        select vault_address, date, total_assets_usd
        from api_aum_fallback
    )
    qualify row_number() over (
        partition by vault_address, date
        order by total_assets_usd desc
    ) = 1
)

-- ============================================================
-- Forward-fill AUM to eliminate day-to-day gaps
-- Vaults only emit UpdateLastTotalAssets on activity (deposit/withdraw/accrual).
-- Without forward-fill, inactive days show as $0, causing massive TVL swings.
--
-- Incremental: for vaults with no new events, carry forward the last known
-- total_assets_usd from the existing table into the incremental window.
-- ============================================================

{% if is_incremental() %}

, last_known_aum as (
    select
        vault_address,
        total_assets_usd
    from {{ this }}
    where date = (
        select max(date) from {{ this }}
        where date < dateadd('day', -3, current_date)
    )
)

{% endif %}

, date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    {% if is_incremental() %}
    where date >= dateadd('day', -3, current_date)
        and date <= current_date
    {% else %}
    where date >= '2024-01-01'
        and date <= current_date
    {% endif %}
)

, vault_date_range as (
    {% if is_incremental() %}
    select distinct vault_address
    from (
        select vault_address from raw_aum_observations
        union
        select vault_address from {{ this }} where date >= dateadd('day', -4, current_date)
    )
    {% else %}
    select
        vault_address,
        min(date) as first_date
    from raw_aum_observations
    group by 1
    {% endif %}
)

, global_max_date as (
    select greatest(
        coalesce((select max(date) from raw_aum_observations), '2024-01-01'),
        current_date - 1
    ) as last_date
)

, vault_dates as (
    select v.vault_address, d.date
    from vault_date_range v
    cross join date_spine d
    cross join global_max_date g
    where d.date <= g.last_date
    {% if not is_incremental() %}
        and d.date >= v.first_date
    {% endif %}
)

, aum_with_carryforward as (
    select
        vd.vault_address,
        vd.date,
        coalesce(
            a.total_assets_usd,
            {% if is_incremental() %}
            lka.total_assets_usd,
            {% endif %}
            null
        ) as total_assets_usd_sparse
    from vault_dates vd
    left join raw_aum_observations a
        on vd.vault_address = a.vault_address
        and vd.date = a.date
    {% if is_incremental() %}
    left join last_known_aum lka
        on vd.vault_address = lka.vault_address
    {% endif %}
)

, aum_forward_filled as (
    select
        vault_address,
        date,
        last_value(total_assets_usd_sparse ignore nulls) over (
            partition by vault_address
            order by date
            rows between unbounded preceding and current row
        ) as total_assets_usd
    from aum_with_carryforward
)

select
    a.vault_address,
    a.date,
    v.vault_name,
    v.vault_symbol,
    v.chain,
    v.chain_id,
    v.asset_symbol,
    v.asset_address,
    v.asset_decimals,
    v.creation_date,
    v.creator_address,
    v.current_apy,
    v.current_net_apy,
    a.total_assets_usd
from aum_forward_filled a
inner join vault_registry v
    on a.vault_address = v.vault_address
where a.total_assets_usd is not null
qualify row_number() over (
    partition by a.vault_address, a.date
    order by a.total_assets_usd desc nulls last
) = 1
