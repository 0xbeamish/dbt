{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="aave",
        schema="core",
        alias="ez_metrics_by_token_type",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

with metrics_by_token as (
    select
        date
        , coalesce(cg.symbol, pt.symbol) as symbol
        , sum(borrows_usd) as borrows
        , sum(supply_usd) as supply
    from {{ ref('fact_aave_deposits_borrows_lender_revenue') }} as t
    left join {{ ref('dim_coingecko_token_map') }} cg
        on lower(cg.contract_address) = lower(t.token_address)
        and lower(cg.chain) = lower(t.chain)
    left join {{ ref('dim_pendle_pt_metadata') }} pt
        on lower(pt.pt_address) = lower(t.token_address)
        and lower(pt.chain) = lower(t.chain)
    group by 1, 2
)
, metrics_by_token_type as (
    select
        date
        , case
            -- RWA: Tokenized real-world assets (treasuries, bonds, credit, gold, yield)
            when upper(symbol) in (
                'BUIDL',    -- BlackRock USD Institutional Digital Liquidity Fund
                'USDY',     -- Ondo US Dollar Yield
                'OUSG',     -- Ondo Short-Term US Government Bond Fund
                'WUSDM',    -- Mountain Protocol wrapped USDM
                'USDM',     -- Mountain Protocol USDM
                'USTB',     -- Superstate Short Duration US Treasuries
                'TBILL',    -- OpenEden T-Bill
                'STBT',     -- Matrixdock Short-Term Treasury Bill
                'SGVT',     -- Ondo Short-Term Government Treasuries
                'BENJI',    -- Franklin Templeton Benji
                'USCC',     -- Hashnote US Credit Collar
                'USYC',     -- Hashnote US Yield Coin
                'JAAA',     -- Jito AAA tokenized credit fund
                'JTRSY',    -- Jito Treasury
                'VBILL',    -- Tokenized T-Bill
                'ACRED',    -- Apollo tokenized credit fund
                'XAUT',     -- Tether Gold (tokenized gold)
                'PAXG'      -- Paxos Gold (tokenized gold)
            ) then 'RWA'
            -- GHO: AAVE's native stablecoin (separated for protocol analysis)
            when upper(symbol) = 'GHO' then 'GHO'
            -- ETH: ETH and all ETH derivatives (LSTs, LRTs, wrapped variants)
            when upper(symbol) in ('ETH', 'WETH', 'STETH', 'WSTETH', 'CBETH', 'RETH', 'WEETH',
                'OSETH', 'EZETH', 'RSETH', 'METH', 'EETH', 'SWETH', 'ANKRETH', 'SFRXETH',
                'FRXETH', 'OETH', 'WOETH', 'ETHX')
                or upper(symbol) ilike '%ETH%' then 'ETH'
            -- BTC: BTC and all BTC derivatives
            when upper(symbol) in ('WBTC', 'CBBTC', 'TBTC', 'SOLVBTC', 'LBTC', 'EBTC', 'SBTC')
                or upper(symbol) ilike '%BTC%' then 'BTC'
            -- Stablecoins: Major stablecoins (excluding GHO which has its own category)
            when upper(symbol) in (
                'USDC', 'USDT', 'DAI', 'SDAI', 'FRAX', 'LUSD', 'CRVUSD', 'PYUSD',
                'USDE', 'SUSDE', 'USDS', 'SUSDS', 'BUSD', 'TUSD', 'GUSD', 'USDP',
                'SUSD', 'EUSD', 'USR', 'USDA', 'DOLA', 'USDB', 'USDD', 'FDUSD',
                'EURC', 'EURS', 'RLUSD'
            )
                or upper(symbol) ilike '%USD%'
                or upper(symbol) ilike '%EUR%' then 'Stablecoins'
            else 'Others'
        end as token_type
        , sum(borrows) as lending_loans
        , sum(supply) as lending_deposits
        -- Tokens with no deposits but active borrows (e.g. GHO, which is minted/borrowed
        -- as a CDP stablecoin, not supplied by depositors) would produce negative TVL.
        -- Floor these to 0 so they don't drag down the aggregate.
        , sum(
            case
                when coalesce(supply, 0) <= 0 and coalesce(borrows, 0) > 0 then 0
                else coalesce(supply, 0) - coalesce(borrows, 0)
            end
        ) as tvl
    from metrics_by_token
    group by 1, 2
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['metrics_by_token_type'], column_name='token_type') }}
)

select
    date_spine.date
    , date_spine.token_type
    , metrics_by_token_type.lending_loans
    , metrics_by_token_type.lending_deposits
    , metrics_by_token_type.tvl
from date_spine
left join metrics_by_token_type using (date, token_type)
