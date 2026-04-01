{{
    config(
        materialized="table",
        database="HIP3",
        snowflake_warehouse="HIP3",
        schema="core",
        alias="ez_metrics_by_token_type",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with hip3_metrics as (
    select
        date
        , provider as dex
        , base_asset_clean as token
        , perp_txns
        , perp_dau
        , fees as perp_fees
        , volume as perp_volume
        , open_interest
        , funding_rate
    from {{ ref('fact_hyperliquid_hip3_metrics') }}
)

, token_classification as (
    select
        token
        , case
            /* ===== A) Indices / Baskets ===== */
            when upper(token) in ('USA500', 'US500', 'SPX500', 'SP500') then 'Indices'
            when upper(token) in ('USTECH', 'XYZ100', 'NDX', 'QQQ', 'NQ') then 'Indices'
            when upper(token) in ('SMALL2000', 'RUT', 'RTY', 'IWM') then 'Indices'
            when upper(token) in ('MAG7', 'SEMIS', 'INFOTECH', 'DEFENSE', 'BIOTECH', 'ENERGY', 'NUCLEAR', 'ROBOT') then 'Indices'
            when upper(token) in ('DJI', 'DOW', 'YM') then 'Indices'

            /* ===== B) Commodities ===== */
            -- Metals
            when upper(token) in ('GOLD', 'SILVER', 'COPPER', 'PLATINUM', 'PALLADIUM', 'ALUMINIUM', 'ALUMINUM', 'XAU', 'XAG', 'HG') then 'Commodities'
            -- Energy
            when upper(token) in ('OIL', 'CL', 'NATGAS', 'USOIL', 'USENERGY', 'WTI', 'BRENT', 'NG', 'CRUDE') then 'Commodities'
            -- Alt energy / nuclear
            when upper(token) in ('URANIUM', 'URA') then 'Commodities'

            /* ===== C) FX ===== */
            when upper(token) in ('EUR', 'JPY', 'GBP', 'AUD', 'CAD', 'CHF', 'CNY', 'HKD', 'SGD', 'NZD', 'MXN', 'ZAR') then 'FX'
            when upper(token) like 'EUR%' or upper(token) like 'USD%' or upper(token) like 'GBP%' or upper(token) like 'JPY%' then 'FX'

            /* ===== D) Single-name Equities ===== */
            -- Big Tech
            when upper(token) in ('NVDA', 'TSLA', 'AMZN', 'GOOGL', 'GOOG', 'META', 'MSFT', 'AAPL', 'NFLX') then 'Equities'
            -- Fintech / Crypto-adjacent
            when upper(token) in ('HOOD', 'COIN', 'CRCL', 'SQ', 'PYPL', 'MSTR', 'AFRM', 'SOFI', 'UPST') then 'Equities'
            -- Semis
            when upper(token) in ('AMD', 'MU', 'INTC', 'TSM', 'AVGO', 'QCOM', 'ASML', 'LRCX', 'AMAT', 'KLAC') then 'Equities'
            -- Enterprise / Software
            when upper(token) in ('ORCL', 'PLTR', 'CRM', 'ADBE', 'SNOW', 'NOW', 'PANW', 'CRWD', 'ZS', 'DDOG', 'NET') then 'Equities'
            -- Consumer / Other
            when upper(token) in ('COST', 'LLY', 'RIVN', 'LCID', 'UBER', 'ABNB', 'DIS', 'NKE', 'SBUX', 'MCD') then 'Equities'
            -- Chinese Equities
            when upper(token) in ('BABA', 'NIO', 'JD', 'BIDU', 'PDD', 'TEMU', 'XPEV', 'LI', 'BILI', 'TME', 'NTES', 'TAL', 'EDU', 'VNET', 'MNSO', 'YUMC', 'ZTO', 'QFIN', 'FINV', 'TIGR', 'FUTU') then 'Chinese Equities'
            -- Financials
            when upper(token) in ('V', 'MA', 'JPM', 'BAC', 'GS', 'MS', 'WFC', 'C', 'AXP', 'BLK', 'SCHW') then 'Equities'
            -- Healthcare
            when upper(token) in ('UNH', 'PFE', 'JNJ', 'ABBV', 'MRK', 'TMO', 'ABT', 'BMY', 'GILD', 'VRTX', 'REGN', 'MRNA', 'ISRG') then 'Equities'
            -- Energy
            when upper(token) in ('XOM', 'CVX', 'COP', 'SLB', 'EOG', 'OXY', 'MPC', 'VLO', 'PSX') then 'Equities'
            -- Private markets (Ventuals)
            when upper(token) in ('OPENAI', 'SPACEX', 'ANTHROPIC', 'STRIPE', 'DATABRICKS', 'DISCORD', 'REDDIT', 'FIGMA', 'CANVA') then 'Equities'

            /* ===== E) Crypto ===== */
            -- Majors (show as their own type)
            when upper(token) in ('BTC', 'ETH', 'SOL', 'HYPE') then 'Crypto Majors'
            -- L1/L2
            when upper(token) in ('ADA', 'BNB', 'SUI', 'LTC', 'BCH', 'AVAX', 'ATOM', 'DOT', 'TON', 'TRX', 'XRP', 'NEAR', 'APT', 'SEI', 'TIA', 'INJ', 'FTM', 'ALGO', 'XLM', 'HBAR', 'VET', 'EOS', 'XTZ', 'EGLD', 'ICP', 'FIL', 'MINA', 'CFX', 'BERA', 'STX') then 'Crypto L1'
            when upper(token) in ('ARB', 'OP', 'MATIC', 'STRK', 'ZK', 'BLAST', 'LINEA', 'BASE', 'MNT', 'IMX', 'METIS') then 'Crypto L2'
            -- DeFi / Infra
            when upper(token) in ('LINK', 'ENA', 'UNI', 'AAVE', 'MKR', 'CRV', 'SNX', 'COMP', 'SUSHI', 'BAL', 'YFI', '1INCH', 'DYDX', 'GMX', 'PENDLE', 'LDO', 'RPL', 'FXS', 'RUNE', 'JUP', 'RAY', 'ONDO', 'PYTH', 'WLD', 'GRT', 'OCEAN') then 'DeFi'
            -- AI/Compute
            when upper(token) in ('RENDER', 'TAO', 'FET', 'RNDR', 'AKT', 'AR') then 'Crypto AI'
            -- Perp / Venue tokens
            when upper(token) in ('LIGHTER', 'DRIFT', 'VRTX', 'KWENTA') then 'Crypto Perps'
            -- Memecoins / High beta
            when upper(token) in ('DOGE', 'SHIB', 'PEPE', 'BONK', 'WIF', 'FLOKI', 'MEME', 'FARTCOIN', 'PUMP', 'POPCAT', 'GOAT', 'PNUT', 'MOODENG', 'TRUMP', 'MELANIA', 'DOGS', 'TURBO', 'BRETT', 'NEIRO', 'MOG', 'SPX', 'MOTHER', 'BOME', 'SLERF', 'MYRO', 'MICHI', 'GIGA', 'SIGMA', 'GRIFFAIN', 'VINE', 'ANIME', 'PENGU', 'AI16Z', 'ZEREBRO', 'FWOG', 'CHILLGUY') then 'Crypto Memecoins'
            -- Privacy / Niche
            when upper(token) in ('XMR', 'ZEC', 'DASH', 'DCR', 'SCRT', 'ROSE', 'ZEN', 'FIRO') then 'Crypto Privacy'
            -- Stablecoins
            when upper(token) in ('USDC', 'USDT', 'DAI', 'FRAX', 'LUSD', 'TUSD', 'GUSD', 'PYUSD', 'USDE', 'FDUSD') then 'Stablecoins'

            else 'Other'
        end as token_type
    from (select distinct token from hip3_metrics)
)

, metrics_with_type as (
    select
        m.date
        , tc.token_type
        , m.perp_txns
        , m.perp_dau
        , m.perp_fees
        , m.perp_volume
        , m.open_interest
    from hip3_metrics m
    left join token_classification tc on m.token = tc.token
)

, aggregated as (
    select
        date
        , token_type
        , sum(perp_txns) as perp_txns
        , max(perp_dau) as perp_dau
        , sum(perp_fees) as perp_fees
        , sum(perp_volume) as perp_volume
        , sum(open_interest) as open_interest
    from metrics_with_type
    group by date, token_type
)

, date_spine as (
    select
        ds.date
        , tt.token_type
    from {{ ref('dim_date_spine') }} ds
    cross join (select distinct token_type from token_classification) tt
    where ds.date >= (select min(date) from hip3_metrics)
      and ds.date < to_date(sysdate())
)

select
    date_spine.date
    , date_spine.token_type
    , aggregated.perp_txns
    , aggregated.perp_dau
    , aggregated.perp_fees
    , aggregated.perp_volume
    , aggregated.open_interest
from date_spine
left join aggregated
    on date_spine.date = aggregated.date
    and date_spine.token_type = aggregated.token_type
order by date_spine.date, date_spine.token_type
