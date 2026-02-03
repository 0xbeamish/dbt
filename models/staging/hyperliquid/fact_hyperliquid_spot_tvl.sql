{{ config(materialized="table", snowflake_warehouse="HYPERLIQUID") }}

-- Backfill from DefiLlama for historical data before first-party extract
with defillama_backfill as (
    select
        t.date,
        t.tvl
    from {{ ref('fact_defillama_protocol_tvls') }} t
    join {{ ref('fact_defillama_protocols') }} p
        on p.id = t.defillama_protocol_id
    where p.name = 'Hyperliquid Spot Orderbook'
)

-- First-party data from Hyperliquid API (new extract)
, first_party_data as (
    select
        date(extraction_date) as date,
        parsed_json:total_spot_orderbook_tvl::float as tvl
    from (
        select
            extraction_date,
            parse_json(source_json) as parsed_json
        from {{ source('PROD_LANDING', 'raw_hyperliquid_spot_orderbook_tvl') }}
        qualify row_number() over (partition by date(extraction_date) order by extraction_date desc) = 1
    )
)

-- Get the first date we have first-party data
, first_party_start_date as (
    select min(date) as start_date
    from first_party_data
)

-- Combine: DefiLlama for historical, first-party for new data
, unified_tvl as (
    -- DefiLlama data before first-party data starts
    select date, tvl
    from defillama_backfill
    where date < (select start_date from first_party_start_date)

    union all

    -- First-party data from start date onwards
    select date, tvl
    from first_party_data
)

, date_spine as (
    select date
    from {{ ref('dim_date_spine') }}
    where date between (select min(date) from unified_tvl) and current_date
)

, joined as (
    select
        spine.date,
        unified_tvl.tvl
    from date_spine spine
    left join unified_tvl on spine.date = unified_tvl.date
)

, forward_filled_tvl as (
    select
        date,
        last_value(tvl ignore nulls) over (
            order by date
            rows between unbounded preceding and current row
        ) as tvl
    from joined
)

select
    date,
    max_by(tvl, date) as tvl,
    'hyperliquid' as app,
    'hyperliquid' as chain,
    'DeFi' as category
from forward_filled_tvl
where date < to_date(sysdate())
group by date
order by date desc
