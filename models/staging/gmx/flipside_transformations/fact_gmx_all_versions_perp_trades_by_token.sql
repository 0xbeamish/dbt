{{
    config(
        materialized="incremental",
        snowflake_warehouse="GMX",
        unique_key=["tx_hash", "event_index", "chain", "version"],
    )
}}

with v1_arbitrum as (
    select
        date_trunc('day', block_timestamp)::date as date,
        block_timestamp,
        tx_hash,
        event_index,
        'arbitrum' as chain,
        'v1' as version,
        lower(decoded_log:indexToken::string) as token_address,
        decoded_log:sizeDelta::number / 1e30 as perp_volume,
        decoded_log:account::string as trader
    from {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }}
    where lower(contract_address) = lower('0x489ee077994B6658eAfA855C308275EAd8097C4A')
        and event_name in ('IncreasePosition', 'DecreasePosition')
        {% if is_incremental() %}
            and block_timestamp >= coalesce(
                dateadd('day', -3, (select max(block_timestamp) from {{ this }})),
                dateadd('day', -14, current_timestamp())
            )
        {% endif %}
),
v1_avalanche as (
    select
        date_trunc('day', block_timestamp)::date as date,
        block_timestamp,
        tx_hash,
        event_index,
        'avalanche' as chain,
        'v1' as version,
        lower(decoded_log:indexToken::string) as token_address,
        decoded_log:sizeDelta::number / 1e30 as perp_volume,
        decoded_log:account::string as trader
    from {{ source('AVALANCHE_FLIPSIDE', 'ez_decoded_event_logs') }}
    where lower(contract_address) = lower('0x9ab2de34a33fb459b538c43f251eb825645e8595')
        and event_name in ('IncreasePosition', 'DecreasePosition')
        {% if is_incremental() %}
            and block_timestamp >= coalesce(
                dateadd('day', -3, (select max(block_timestamp) from {{ this }})),
                dateadd('day', -14, current_timestamp())
            )
        {% endif %}
),
v2_arbitrum as (
    select
        date_trunc('day', e.block_timestamp)::date as date,
        e.block_timestamp,
        e.tx_hash,
        e.event_index,
        'arbitrum' as chain,
        'v2' as version,
        lower(m.index_token_address) as token_address,
        e.decoded_log:eventData[1][0][12][1]::number / 1e30 as perp_volume,
        e.decoded_log:eventData[0][0][0][1]::string as trader
    from {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }} e
    left join {{ ref('dim_gmx_v2_arbitrum_market_to_underlying') }} m
        on lower(m.market) = lower(e.decoded_log:eventData[0][0][1][1]::string)
    where lower(e.contract_address) = lower('0xC8ee91A54287DB53897056e12D9819156D3822Fb')
        and e.decoded_log:eventName::string in ('PositionIncrease', 'PositionDecrease')
        {% if is_incremental() %}
            and e.block_timestamp >= coalesce(
                dateadd('day', -3, (select max(block_timestamp) from {{ this }})),
                dateadd('day', -14, current_timestamp())
            )
        {% endif %}
),
v2_avalanche as (
    select
        date_trunc('day', e.block_timestamp)::date as date,
        e.block_timestamp,
        e.tx_hash,
        e.event_index,
        'avalanche' as chain,
        'v2' as version,
        lower(m.index_token_address) as token_address,
        e.decoded_log:eventData[1][0][12][1]::number / 1e30 as perp_volume,
        e.decoded_log:eventData[0][0][0][1]::string as trader
    from {{ source('AVALANCHE_FLIPSIDE', 'ez_decoded_event_logs') }} e
    left join {{ ref('dim_gmx_v2_avalanche_market_to_underlying') }} m
        on lower(m.market) = lower(e.decoded_log:eventData[0][0][1][1]::string)
    where lower(e.contract_address) = lower('0xDb17B211c34240B014ab6d61d4A31FA0C0e20c26')
        and e.decoded_log:eventName::string in ('PositionIncrease', 'PositionDecrease')
        {% if is_incremental() %}
            and e.block_timestamp >= coalesce(
                dateadd('day', -3, (select max(block_timestamp) from {{ this }})),
                dateadd('day', -14, current_timestamp())
            )
        {% endif %}
),
all_trades as (
    select * from v1_arbitrum
    union all
    select * from v1_avalanche
    union all
    select * from v2_arbitrum
    union all
    select * from v2_avalanche
),
tokens as (
    select 'arbitrum' as chain, lower(address) as token_address, upper(symbol) as token
    from {{ ref('fact_gmx_v2_arbitrum_tokens') }}
    union all
    select 'avalanche' as chain, lower(address) as token_address, upper(symbol) as token
    from {{ ref('fact_gmx_v2_avalanche_tokens') }}
)

select
    all_trades.date,
    all_trades.block_timestamp,
    all_trades.tx_hash,
    all_trades.event_index,
    all_trades.chain,
    all_trades.version,
    all_trades.token_address,
    coalesce(tokens.token, upper(all_trades.token_address)) as token,
    all_trades.perp_volume,
    all_trades.trader
from all_trades
left join tokens
    on tokens.chain = all_trades.chain
    and tokens.token_address = all_trades.token_address
where all_trades.token_address is not null
    and all_trades.perp_volume > 0
