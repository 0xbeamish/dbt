{{
    config(
        materialized="table",
        snowflake_warehouse="marinade",
        database="marinade",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with marinade_tvl as (
    select
        date
        , liquid
        , native
        , tvl
    from {{ ref("fact_marinade_tvl") }}
)
, marinade_dau_txns as (
    select
        date
        , dau
        , txns
    from {{ ref("fact_marinade_dau_txns") }}
)
, marinade_v1_fees as (
    select
        date
        , coalesce(unstaking_fees, 0) as unstaking_fees
        , coalesce(fees_native, 0) as fees_native
    from {{ ref("fact_marinade_v1_fees") }}
)
, marinade_v2_fees as (
    select
        date
        , coalesce(fees_native, 0) as fees_native
    from {{ ref("fact_marinade_fees") }}
)
, marinade_fees as (
    select
        coalesce(marinade_v1_fees.date, marinade_v2_fees.date) as date
        , coalesce(marinade_v1_fees.unstaking_fees, 0) as unstaking_fees_native
        , coalesce(marinade_v1_fees.fees_native, 0) + coalesce(marinade_v2_fees.fees_native, 0) as fees_native
    from marinade_v1_fees
    full outer join marinade_v2_fees using (date)
)
, marinade_circulating_supply as (
    select
        date
        , coalesce(circulating_supply, 0) as circulating_supply
    from {{ ref("fact_marinade_circulating_supply") }}
)
, solana_price as (
    select * from ({{ get_coingecko_price_with_latest("solana") }}) 
)
, market_metrics as (
    {{ get_coingecko_metrics("marinade") }}
)
, date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'marinade_tvl',
            'marinade_dau_txns',
            'marinade_fees',
            'marinade_circulating_supply',
            'solana_price',
            'market_metrics'
        ]
    ) }}
)

select
    date_spine.date
    , 'marinade' as artemis_id
    , 'solana' as chain

     -- Standardized Metrics
    , market_metrics.price as price
    , market_metrics.market_cap as market_cap
    , market_metrics.fdmc as fdmc
    , market_metrics.token_volume as token_volume

    -- Usage Data
    , marinade_dau_txns.dau as lst_dau
    , marinade_dau_txns.dau as dau
    , marinade_dau_txns.txns as lst_txns
    , marinade_dau_txns.txns as txns
    , marinade_tvl.tvl * solana_price.price as lst_tvl
    , marinade_tvl.tvl * solana_price.price as tvl

    -- Fee Data
    , marinade_fees.unstaking_fees_native * solana_price.price as unstaking_fees
    , marinade_fees.fees_native * solana_price.price as lst_fees
    , marinade_fees.unstaking_fees_native * solana_price.price + marinade_fees.fees_native * solana_price.price as fees
    , case when 
        marinade_tvl.date < '2024-08-18' then marinade_fees.unstaking_fees_native * solana_price.price * 0.25 + marinade_fees.fees_native * solana_price.price -- v1 - 25% goes to treasury (Fees to Holders)
        else marinade_fees.fees_native * solana_price.price -- v2 fees (2024-08-18 and after) - validator bids
    end as treasury_fee_allocation
    , case when 
        marinade_tvl.date < '2024-08-18' then marinade_fees.unstaking_fees_native * solana_price.price * 0.75  -- v1 - unstaking fees 75% goes to LP (Fees to Suppliers) 
        else 0  -- when v2 fees are active, none goes to LP (Fees to Suppliers)
    end as service_fee_allocation

    -- Financial Statements
    , treasury_fee_allocation as revenue

    -- Supply Metrics
    , marinade_circulating_supply.circulating_supply as circulating_supply_native

from date_spine
left join marinade_tvl using (date)
left join marinade_dau_txns using (date)
left join marinade_fees using (date)
left join marinade_circulating_supply using (date)
left join solana_price using (date)
left join market_metrics using (date)

order by date_spine.date desc