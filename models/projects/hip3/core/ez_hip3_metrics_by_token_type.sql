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

WITH hip3_metrics AS (
    SELECT
        date
        , provider AS dex
        , base_asset_clean AS token
        , perp_txns
        , perp_dau
        , fees AS perp_fees
        , volume AS perp_volume
        , open_interest
        , funding_rate
    FROM {{ ref('fact_hyperliquid_hip3_metrics') }}
)

, token_classification AS (
    SELECT
        token
        , CASE
            /* ===== A) Indices / Baskets ===== */
            WHEN
                upper(token) IN ('USA500', 'US500', 'SPX500', 'SP500')
                THEN 'Indices'
            WHEN
                upper(token) IN ('USTECH', 'XYZ100', 'NDX', 'QQQ', 'NQ')
                THEN 'Indices'
            WHEN
                upper(token) IN ('SMALL2000', 'RUT', 'RTY', 'IWM')
                THEN 'Indices'
            WHEN
                upper(token) IN (
                    'MAG7'
                    , 'SEMIS'
                    , 'INFOTECH'
                    , 'DEFENSE'
                    , 'BIOTECH'
                    , 'ENERGY'
                    , 'NUCLEAR'
                    , 'ROBOT'
                )
                THEN 'Indices'
            WHEN upper(token) IN ('DJI', 'DOW', 'YM') THEN 'Indices'
            WHEN
                upper(token) IN ('EWJ', 'EWY', 'KWEB', 'SEMI', 'LIT', 'USBOND')
                THEN 'Indices'

            /* ===== B) Commodities ===== */
            -- Metals
            WHEN
                upper(token) IN (
                    'GOLD'
                    , 'SILVER'
                    , 'COPPER'
                    , 'PLATINUM'
                    , 'PALLADIUM'
                    , 'ALUMINIUM'
                    , 'ALUMINUM'
                    , 'XAU'
                    , 'XAG'
                    , 'HG'
                )
                THEN 'Commodities'
            -- Energy
            WHEN
                upper(token) IN (
                    'OIL'
                    , 'CL'
                    , 'NATGAS'
                    , 'USOIL'
                    , 'USENERGY'
                    , 'WTI'
                    , 'BRENT'
                    , 'NG'
                    , 'CRUDE'
                )
                THEN 'Commodities'
            -- Alt energy / nuclear
            WHEN upper(token) IN ('URANIUM', 'URA') THEN 'Commodities'
            -- Additional commodities
            WHEN upper(token) IN ('BRENTOIL', 'GLDMINE') THEN 'Commodities'

            /* ===== C) FX ===== */
            WHEN
                upper(token) IN (
                    'EUR'
                    , 'JPY'
                    , 'GBP'
                    , 'AUD'
                    , 'CAD'
                    , 'CHF'
                    , 'CNY'
                    , 'HKD'
                    , 'SGD'
                    , 'NZD'
                    , 'MXN'
                    , 'ZAR'
                )
                THEN 'FX'
            WHEN
                upper(token) LIKE 'EUR%'
                OR upper(token) LIKE 'USD%'
                OR upper(token) LIKE 'GBP%'
                OR upper(token) LIKE 'JPY%'
                THEN 'FX'

            /* ===== D) Single-name Equities ===== */
            -- Big Tech
            WHEN
                upper(token) IN (
                    'NVDA'
                    , 'TSLA'
                    , 'AMZN'
                    , 'GOOGL'
                    , 'GOOG'
                    , 'META'
                    , 'MSFT'
                    , 'AAPL'
                    , 'NFLX'
                )
                THEN 'Equities'
            -- Fintech / Crypto-adjacent
            WHEN
                upper(token) IN (
                    'HOOD'
                    , 'COIN'
                    , 'CRCL'
                    , 'SQ'
                    , 'PYPL'
                    , 'MSTR'
                    , 'AFRM'
                    , 'SOFI'
                    , 'UPST'
                )
                THEN 'Equities'
            -- Semis
            WHEN
                upper(token) IN (
                    'AMD'
                    , 'MU'
                    , 'INTC'
                    , 'TSM'
                    , 'AVGO'
                    , 'QCOM'
                    , 'ASML'
                    , 'LRCX'
                    , 'AMAT'
                    , 'KLAC'
                )
                THEN 'Equities'
            -- Enterprise / Software
            WHEN
                upper(token) IN (
                    'ORCL'
                    , 'PLTR'
                    , 'CRM'
                    , 'ADBE'
                    , 'SNOW'
                    , 'NOW'
                    , 'PANW'
                    , 'CRWD'
                    , 'ZS'
                    , 'DDOG'
                    , 'NET'
                )
                THEN 'Equities'
            -- Consumer / Other
            WHEN
                upper(token) IN (
                    'COST'
                    , 'LLY'
                    , 'RIVN'
                    , 'LCID'
                    , 'UBER'
                    , 'ABNB'
                    , 'DIS'
                    , 'NKE'
                    , 'SBUX'
                    , 'MCD'
                )
                THEN 'Equities'
            -- Chinese Equities
            WHEN
                upper(token) IN (
                    'BABA'
                    , 'NIO'
                    , 'JD'
                    , 'BIDU'
                    , 'PDD'
                    , 'TEMU'
                    , 'XPEV'
                    , 'LI'
                    , 'BILI'
                    , 'TME'
                    , 'NTES'
                    , 'TAL'
                    , 'EDU'
                    , 'VNET'
                    , 'MNSO'
                    , 'YUMC'
                    , 'ZTO'
                    , 'QFIN'
                    , 'FINV'
                    , 'TIGR'
                    , 'FUTU'
                )
                THEN 'Chinese Equities'
            -- Financials
            WHEN
                upper(token) IN (
                    'V'
                    , 'MA'
                    , 'JPM'
                    , 'BAC'
                    , 'GS'
                    , 'MS'
                    , 'WFC'
                    , 'C'
                    , 'AXP'
                    , 'BLK'
                    , 'SCHW'
                )
                THEN 'Equities'
            -- Healthcare
            WHEN
                upper(token) IN (
                    'UNH'
                    , 'PFE'
                    , 'JNJ'
                    , 'ABBV'
                    , 'MRK'
                    , 'TMO'
                    , 'ABT'
                    , 'BMY'
                    , 'GILD'
                    , 'VRTX'
                    , 'REGN'
                    , 'MRNA'
                    , 'ISRG'
                )
                THEN 'Equities'
            -- Energy
            WHEN
                upper(token) IN (
                    'XOM'
                    , 'CVX'
                    , 'COP'
                    , 'SLB'
                    , 'EOG'
                    , 'OXY'
                    , 'MPC'
                    , 'VLO'
                    , 'PSX'
                )
                THEN 'Equities'
            -- Private markets (Ventuals)
            WHEN
                upper(token) IN (
                    'OPENAI'
                    , 'SPACEX'
                    , 'ANTHROPIC'
                    , 'STRIPE'
                    , 'DATABRICKS'
                    , 'DISCORD'
                    , 'REDDIT'
                    , 'FIGMA'
                    , 'CANVA'
                )
                THEN 'Equities'
            -- Defense / Industrial
            WHEN
                upper(token) IN (
                    'RTX', 'LMT', 'GD', 'NOC', 'BA', 'IP', 'CAT', 'DE', 'MMM'
                )
                THEN 'Equities'
            -- AI Infrastructure
            WHEN upper(token) IN ('CRWV') THEN 'Equities'
            -- Storage / Memory Semis
            WHEN upper(token) IN ('SNDK', 'WDC', 'SKHX') THEN 'Equities'
            -- Asian Equities (non-Chinese)
            WHEN
                upper(token) IN (
                    'HYUNDAI', 'TOYOTA', 'SAMSUNG', 'SONY', 'SOFTBANK'
                )
                THEN 'Equities'

            /* ===== E) Crypto ===== */
            -- Majors (show as their own type)
            WHEN
                upper(token) IN ('BTC', 'ETH', 'SOL', 'HYPE')
                THEN 'Crypto Majors'
            -- L1/L2
            WHEN
                upper(token) IN (
                    'ADA'
                    , 'BNB'
                    , 'SUI'
                    , 'LTC'
                    , 'BCH'
                    , 'AVAX'
                    , 'ATOM'
                    , 'DOT'
                    , 'TON'
                    , 'TRX'
                    , 'XRP'
                    , 'NEAR'
                    , 'APT'
                    , 'SEI'
                    , 'TIA'
                    , 'INJ'
                    , 'FTM'
                    , 'ALGO'
                    , 'XLM'
                    , 'HBAR'
                    , 'VET'
                    , 'EOS'
                    , 'XTZ'
                    , 'EGLD'
                    , 'ICP'
                    , 'FIL'
                    , 'MINA'
                    , 'CFX'
                    , 'BERA'
                    , 'STX'
                )
                THEN 'Crypto L1'
            WHEN
                upper(token) IN (
                    'ARB'
                    , 'OP'
                    , 'MATIC'
                    , 'STRK'
                    , 'ZK'
                    , 'BLAST'
                    , 'LINEA'
                    , 'BASE'
                    , 'MNT'
                    , 'IMX'
                    , 'METIS'
                )
                THEN 'Crypto L2'
            -- DeFi / Infra
            WHEN
                upper(token) IN (
                    'LINK'
                    , 'ENA'
                    , 'UNI'
                    , 'AAVE'
                    , 'MKR'
                    , 'CRV'
                    , 'SNX'
                    , 'COMP'
                    , 'SUSHI'
                    , 'BAL'
                    , 'YFI'
                    , '1INCH'
                    , 'DYDX'
                    , 'GMX'
                    , 'PENDLE'
                    , 'LDO'
                    , 'RPL'
                    , 'FXS'
                    , 'RUNE'
                    , 'JUP'
                    , 'RAY'
                    , 'ONDO'
                    , 'PYTH'
                    , 'WLD'
                    , 'GRT'
                    , 'OCEAN'
                )
                THEN 'DeFi'
            -- AI/Compute
            WHEN
                upper(token) IN ('RENDER', 'TAO', 'FET', 'RNDR', 'AKT', 'AR')
                THEN 'Crypto AI'
            -- Perp / Venue tokens
            WHEN
                upper(token) IN ('LIGHTER', 'DRIFT', 'VRTX', 'KWENTA')
                THEN 'Crypto Perps'
            -- Memecoins / High beta
            WHEN
                upper(token) IN (
                    'DOGE'
                    , 'SHIB'
                    , 'PEPE'
                    , 'BONK'
                    , 'WIF'
                    , 'FLOKI'
                    , 'MEME'
                    , 'FARTCOIN'
                    , 'PUMP'
                    , 'POPCAT'
                    , 'GOAT'
                    , 'PNUT'
                    , 'MOODENG'
                    , 'TRUMP'
                    , 'MELANIA'
                    , 'DOGS'
                    , 'TURBO'
                    , 'BRETT'
                    , 'NEIRO'
                    , 'MOG'
                    , 'SPX'
                    , 'MOTHER'
                    , 'BOME'
                    , 'SLERF'
                    , 'MYRO'
                    , 'MICHI'
                    , 'GIGA'
                    , 'SIGMA'
                    , 'GRIFFAIN'
                    , 'VINE'
                    , 'ANIME'
                    , 'PENGU'
                    , 'AI16Z'
                    , 'ZEREBRO'
                    , 'FWOG'
                    , 'CHILLGUY'
                )
                THEN 'Crypto Memecoins'
            WHEN
                upper(token) IN (
                    '1000PEPE', '1000SHIB', '1000BONK', '1000FLOKI'
                )
                THEN 'Crypto Memecoins'
            -- Privacy / Niche
            WHEN
                upper(token) IN (
                    'XMR', 'ZEC', 'DASH', 'DCR', 'SCRT', 'ROSE', 'ZEN', 'FIRO'
                )
                THEN 'Crypto Privacy'
            -- Stablecoins
            WHEN
                upper(token) IN (
                    'USDC'
                    , 'USDT'
                    , 'DAI'
                    , 'FRAX'
                    , 'LUSD'
                    , 'TUSD'
                    , 'GUSD'
                    , 'PYUSD'
                    , 'USDE'
                    , 'FDUSD'
                )
                THEN 'Stablecoins'

            ELSE 'Other'
        END AS token_type
    FROM (SELECT DISTINCT token FROM hip3_metrics)
)

, metrics_with_type AS (
    SELECT
        m.date
        , tc.token_type
        , m.perp_txns
        , m.perp_dau
        , m.perp_fees
        , m.perp_volume
        , m.open_interest
    FROM hip3_metrics AS m
    LEFT JOIN token_classification AS tc ON m.token = tc.token
)

, aggregated AS (
    SELECT
        date
        , token_type
        , sum(perp_txns) AS perp_txns
        , max(perp_dau) AS perp_dau
        , sum(perp_fees) AS perp_fees
        , sum(perp_volume) AS perp_volume
        , sum(open_interest) AS open_interest
    FROM metrics_with_type
    GROUP BY date, token_type
)

, date_spine AS (
    SELECT
        ds.date
        , tt.token_type
    FROM {{ ref('dim_date_spine') }} AS ds
    CROSS JOIN (SELECT DISTINCT token_type FROM token_classification) AS tt
    WHERE
        ds.date >= (SELECT min(date) FROM hip3_metrics)
        AND ds.date < to_date(sysdate())
)

SELECT
    date_spine.date
    , date_spine.token_type
    , aggregated.perp_txns
    , aggregated.perp_dau
    , aggregated.perp_fees
    , aggregated.perp_volume
    , aggregated.open_interest
FROM date_spine
LEFT JOIN aggregated
    ON
        date_spine.date = aggregated.date
        AND date_spine.token_type = aggregated.token_type
ORDER BY date_spine.date, date_spine.token_type
