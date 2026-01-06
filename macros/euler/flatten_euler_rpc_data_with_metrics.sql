{% macro flatten_euler_rpc_data_with_metrics(chain, contract_address) %}
with flattened as (
    SELECT
        a.value:accumulated_fees_assets::number as accumulated_fees_assets,
        a.value:asset::string as asset,
        a.value:cash::number as cash,
        a.value:date::date as date,
        a.value:decimals::number as decimals,
        a.value:fee_receiver::string as fee_receiver,
        a.value:interest_fee::number as interest_fee,
        a.value:interest_rate::number as interest_rate,
        a.value:name::string as name,
        a.value:protocol_fee_receiver::string as protocol_fee_receiver,
        a.value:protocol_fee_share::number as protocol_fee_share,
        a.value:symbol::string as symbol,
        a.value:total_assets::number as total_assets,
        a.value:total_borrows::number as total_borrows,
        a.value:total_supply::number as total_supply,
        a.value:vault::string as vault
    FROM landing_database.prod_landing.raw_euler_{{ chain }}_rpc_data,
    LATERAL FLATTEN(input => parse_json(source_json)) a
    QUALIFY ROW_NUMBER() OVER (PARTITION BY date, vault ORDER BY extraction_date DESC) = 1
)
, prices as (
    {{ get_daily_token_prices_for_chain(chain) }}
)
, pendle_pt_metadata as (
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
select 
    -- Identifiers
    f.date,
    f.vault as vault_address,
    l.vault_name as vault_name,
    f.asset as asset_address,
    f.symbol,
    f.name,
    '{{ chain }}' as chain,
    
    -- Core metrics (native units)
    f.total_borrows / power(10, f.decimals) as total_borrows_native,
    f.total_assets / power(10, f.decimals) as total_assets_native,
    f.cash / power(10, f.decimals) as cash_native,
    f.total_supply / power(10, f.decimals) as total_supply_native,
    f.accumulated_fees_assets / power(10, f.decimals) as accumulated_fees_native,
    
    -- Core metrics (USD)
    total_borrows_native * p.price as total_borrows_usd,
    total_assets_native * p.price as total_assets_usd,
    cash_native * p.price as cash_usd,
    total_supply_native * p.price as total_supply_usd,
    accumulated_fees_native * p.price as accumulated_fees_usd,
    
    -- Utilization metrics
    case 
        when f.total_assets > 0 then f.total_borrows / f.total_assets 
        else 0 
    end as utilization_rate,
    
    case 
        when f.total_supply > 0 then f.total_assets / f.total_supply 
        else 0 
    end as share_price,
    
    -- Interest rates (annualized)
    (f.interest_rate) * 24 * 3600 / 1e27 as daily_borrow_rate,
    daily_borrow_rate * 365 as borrow_apr,
    
    -- Fee rates
    f.interest_fee / 10000.0 as interest_fee_rate,
    f.protocol_fee_share / 10000.0 as protocol_fee_share_rate,
    
    -- Fee calculations
    -- Total gross interest (what borrowers pay annually)
    (total_borrows_native) * daily_borrow_rate as gross_interest_native,
    (total_borrows_usd) * daily_borrow_rate as gross_interest_usd,
    
    -- Total fees taken (protocol + governor)
    (total_borrows_native) * daily_borrow_rate * interest_fee_rate as total_fees_native,
    (total_borrows_usd) * daily_borrow_rate * interest_fee_rate as total_fees_usd,
    
    -- Protocol fees
    total_fees_native * protocol_fee_share_rate as protocol_fees_native,
    total_fees_usd * protocol_fee_share_rate as protocol_fees_usd,
    
    -- Governor fees  
    total_fees_native * (1 - protocol_fee_share_rate) as governor_fees_native,
    total_fees_usd * (1 - protocol_fee_share_rate) as governor_fees_usd,
    
    -- Supplier earnings (net interest after fees)
    total_borrows_native * daily_borrow_rate * (1 - interest_fee_rate) as supplier_earnings_native,
    total_borrows_usd * daily_borrow_rate * (1 - interest_fee_rate) as supplier_earnings_usd,
    
    -- Supplier APR
    case 
        when total_assets > 0 then 
            (supplier_earnings_usd) / total_assets_usd
        else 0 
    end as supplier_apr,
    
    -- Raw data for reference
    p.price as token_price_usd,
    f.decimals,
    f.fee_receiver,
    f.protocol_fee_receiver

from flattened f
left join pendle_pt_metadata ON lower(f.asset) = lower(pendle_pt_metadata.pt_address)
left join prices p
    on f.date = p.date
    and (
        coalesce(lower(pendle_pt_metadata.yield_token), lower(f.asset)) = lower(p.contract_address)
    )
    AND not (
        lower(f.asset) = lower('0x09d4214c03d01f49544c0448dbe3a27f768f2b34') and f.date between '2025-09-16' and '2025-09-22' and '{{ chain }}' = 'ethereum' -- Pricing data issue for rUSD on Ethereum on these dates. Data shows $200 but should be $1.
    )
    AND not (
        lower(f.asset) = lower('0x14d9143BEcC348920b68D123687045db49a016C6') and f.date between '2025-09-13' and '2025-09-20' and '{{ chain }}' = 'unichain' -- Pricing data issue for sUSDC on Unichain on these dates. Data shows $200 but should be $1.
    )
    AND not (
        lower(f.asset) = lower('0x841C92bfF53c81cDdb8ad557096B30C93fddb394') and '{{ chain }}' = 'base' -- Multiple pricing data issues for wsoETH on Base - filter out the entire vault.
    )
left join {{ ref("fact_euler_labels") }} l 
    on lower(f.vault) = lower(l.vault_address)
    
{% endmacro %}