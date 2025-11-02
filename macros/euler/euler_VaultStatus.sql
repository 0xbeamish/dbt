{% macro euler_VaultStatus(chain, contract_address) %}
    with
    prices as ({{ get_multiple_coingecko_price_with_latest(chain) }})
    , pendle_assets as (
        select
            distinct
                pt_address
                , sy_address
                , yield_token
                , assetinfo_address
                , pt.symbol as pt_symbol
                , pt.decimals as pt_decimals
        from 
            {{ ref('fact_pendle_sy_info') }}
        left join {{ ref('dim_pendle_ethereum_market_metadata') }} using(sy_address)
        left join {{ ref('dim_pendle_pt_metadata') }} pt using(pt_address)
        where yield_token is not null
    )
    , euler_vault_status as 
    (
        select
            events.block_timestamp
            , events.transaction_hash
            , events.event_index
            , vaults.proxy_address as vault_address
            , vaults.asset_token_address as asset_address
            , coalesce(lower(pa.yield_token), lower(vaults.asset_token_address)) as price_contract_address
            , events.decoded_log:"accumulatedFees"::float as accumulated_fees
            , events.decoded_log:"cash"::float as cash
            , events.decoded_log:"interestAccumulator"::float as interest_accumulator
            , events.decoded_log:"interestRate"::float as interest_rate
            , events.decoded_log:"timestamp"::integer as timestamp
            , events.decoded_log:"totalBorrows"::float as total_borrows
            , events.decoded_log:"totalShares"::float as total_shares
            , prices.price as price
            , coalesce(pa.pt_symbol, prices.symbol) as symbol
            , coalesce(pa.pt_decimals, prices.decimals) as decimals
        from {{ ref("fact_" ~ chain ~ "_decoded_events") }} events
        inner join {{ ref("fact_euler_" ~ chain ~ "_event_ProxyCreated") }} vaults 
            on lower(events.contract_address) = lower(vaults.proxy_address)
        left join pendle_assets pa
            on lower(pa.pt_address) = lower(vaults.asset_token_address)
        left join prices
            on prices.date = events.block_timestamp::date
            and ((lower(prices.contract_address) = coalesce(pa.yield_token, lower(vaults.asset_token_address)))
            or (lower(prices.contract_address) = lower(pa.assetinfo_address) and pa.assetinfo_address is not null))
        where events.event_name = 'VaultStatus'
        {% if is_incremental() %}
            and events.block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}
    )
    select 
        max(block_timestamp) as block_timestamp
        , transaction_hash
        , event_index
        , max(vault_address) as vault_address
        , max(asset_address) as asset_address
        , max(accumulated_fees) as accumulated_fees
        , max(cash) as cash
        , max(interest_accumulator) as interest_accumulator
        , max(interest_rate) as interest_rate
        , max(timestamp) as timestamp
        , max(total_borrows) as total_borrows
        , max(total_shares) as total_shares
        , max(price) as price
        , max(decimals) as decimals
        , max(symbol) as symbol
    from euler_vault_status
    group by transaction_hash, event_index
{% endmacro %}
