{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
        database="hyperliquid",
        schema="core",
        alias="ez_metrics_by_token_type",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

WITH
distinct_tokens AS (
    SELECT DISTINCT base_asset AS token_raw
    FROM {{ ref('fact_hyperliquid_trades') }}
)

, distinct_tokens_canonical AS (
    SELECT DISTINCT
        CASE
            WHEN
                upper(token_raw) IN (
                    'USOL'
                    , 'UPUMP'
                    , 'UXPL'
                    , 'UFART'
                    , 'UBTC'
                    , 'UETH'
                    , 'UBONK'
                    , 'UMON'
                    , 'UENA'
                )
                THEN substr(token_raw, 2)
            ELSE upper(token_raw)
        END AS token
    FROM distinct_tokens
)

, date_token_spine AS (
    SELECT
        ds.date
        , dt.token
    FROM {{ ref('dim_date_spine') }} AS ds
    CROSS JOIN distinct_tokens_canonical AS dt
    WHERE
        ds.date >= '2023-06-13'
        AND ds.date < to_date(sysdate())
)

, perp_volume_data AS (
    SELECT
        date
        , trading_volume AS perp_volume
        , CASE
            WHEN
                upper(token) IN (
                    'USOL'
                    , 'UPUMP'
                    , 'UXPL'
                    , 'UFART'
                    , 'UBTC'
                    , 'UETH'
                    , 'UBONK'
                    , 'UMON'
                    , 'UENA'
                )
                THEN substr(upper(token), 2)
            ELSE upper(token)
        END AS token
    FROM {{ ref('fact_hyperliquid_perp_volume') }}
    WHERE token NOT ILIKE '%:%'
)

, open_interest_data AS (
    SELECT
        date
        , open_interest
        , CASE
            WHEN
                upper(token) IN (
                    'USOL'
                    , 'UPUMP'
                    , 'UXPL'
                    , 'UFART'
                    , 'UBTC'
                    , 'UETH'
                    , 'UBONK'
                    , 'UMON'
                    , 'UENA'
                )
                THEN substr(upper(token), 2)
            ELSE upper(token)
        END AS token
    FROM {{ ref('fact_hyperliquid_open_interest') }}
    WHERE token NOT ILIKE '%:%'
)

, daily_transactions_data AS (
    SELECT
        date
        , base_asset AS token
        , count(*) AS trades
    FROM {{ ref('fact_hyperliquid_perp_trades') }}
    GROUP BY date, base_asset
)

, perp_dau_data AS (
    SELECT
        date
        , total_unique_traders
        , token
    FROM {{ ref('fact_hyperliquid_perp_dau') }}
)

, liquidation_data AS (
    SELECT
        date
        , token
        , liquidation
    FROM {{ ref('fact_hyperliquid_liquidation') }}
)

, volume_by_base_asset_and_trade_type AS (
    SELECT
        date
        , trade_type
        , volume
        , CASE
            WHEN
                upper(token) IN (
                    'UBTC'
                    , 'UETH'
                    , 'USOL'
                    , 'UAVAX'
                    , 'UBNB'
                    , 'UATOM'
                    , 'UDOGE'
                    , 'UBONK'
                    , 'UMON'
                    , 'UPUMP'
                    , 'UXPL'
                    , 'UFART'
                    , 'UENA'
                )
                THEN substr(upper(token), 2)
            ELSE upper(token)
        END AS token
    FROM {{ ref('fact_hyperliquid_volume_by_base_asset_and_trade_type') }}
)

, hip3_data AS (
    SELECT
        date
        , volume AS perp_volume
        , perp_txns
        , perp_dau
        , open_interest
        , upper(provider) || ':' || upper(base_asset_clean) AS token
    FROM {{ ref('fact_hyperliquid_hip3_metrics') }}
)

, combined_data AS (
    SELECT
        ds.date
        , ds.token
        , sv.volume AS spot_volume
        , liq.liquidation
        , coalesce(pv.perp_volume, hip3.perp_volume) AS perp_volume
        , coalesce(oi.open_interest, hip3.open_interest) AS open_interest
        , coalesce(tx.trades, hip3.perp_txns) AS trades
        , coalesce(dau.total_unique_traders, hip3.perp_dau)
            AS total_unique_traders
    FROM date_token_spine AS ds

    LEFT JOIN open_interest_data AS oi
        ON ds.date = oi.date AND ds.token = oi.token

    LEFT JOIN daily_transactions_data AS tx
        ON ds.date = tx.date AND ds.token = tx.token

    LEFT JOIN perp_dau_data AS dau
        ON ds.date = dau.date AND ds.token = dau.token

    LEFT JOIN perp_volume_data AS pv
        ON ds.date = pv.date AND ds.token = pv.token

    LEFT JOIN liquidation_data AS liq
        ON ds.date = liq.date AND ds.token = liq.token

    LEFT JOIN hip3_data AS hip3
        ON ds.date = hip3.date AND ds.token = hip3.token

    LEFT JOIN volume_by_base_asset_and_trade_type AS sv
        ON
            ds.date = sv.date
            AND ds.token = sv.token
            AND sv.trade_type = 'spot'
)

, token_groups AS (
    WITH base AS (
        SELECT DISTINCT token
        FROM combined_data
    )

    , norm AS (
        SELECT
            token
            , CASE
                WHEN
                    position(':' IN upper(token)) > 0
                    THEN split_part(upper(token), ':', 1)
            END AS namespace_u
            , CASE
                WHEN
                    position(':' IN upper(token)) > 0
                    THEN split_part(upper(token), ':', 2)
                ELSE upper(token)
            END AS sym_raw
            , CASE
                WHEN position(':' IN upper(token)) > 0
                    THEN trim(split_part(upper(token), ':', 2))
                ELSE regexp_replace(upper(token), '[0-9]+$', '')
            END AS sym_no_suffix
        FROM base
    )

    , final AS (
        SELECT
            token
            , namespace_u
            , CASE
                WHEN
                    sym_no_suffix IN (
                        'UBTC'
                        , 'UETH'
                        , 'USOL'
                        , 'UAVAX'
                        , 'UBNB'
                        , 'UATOM'
                        , 'UDOGE'
                        , 'UBONK'
                        , 'UMON'
                        , 'UPUMP'
                        , 'UXPL'
                        , 'UFART'
                        , 'UENA'
                    )
                    THEN substr(sym_no_suffix, 2)
                ELSE sym_no_suffix
            END AS sym
        FROM norm
    )

    SELECT
        token
        , CASE
            /* ===== Majors ===== */
            WHEN sym IN ('ETH', 'BTC', 'SOL', 'HYPE') THEN sym

            /* ===== Commodities ===== */
            WHEN (namespace_u IN ('FLX', 'XYZ', 'KM', 'CASH') AND sym IN (
                'GOLD'
                , 'SILVER'
                , 'OIL'
                , 'WTI'
                , 'BRENT'
                , 'BRENTOIL'
                , 'CL'
                , 'NATGAS'
                , 'USOIL'
                , 'CRUDE'
                , 'NG'
                , 'GAS'
                , 'COPPER'
                , 'PLATINUM'
                , 'PALLADIUM'
                , 'ALUMINIUM', 'ALUMINUM', 'URANIUM'
            ))
            OR sym IN (
                'PAXG', 'XAUT', 'GOLD', 'SILVER', 'BRENTOIL', 'CL', 'NATGAS'
                , 'CRUDE', 'COPPER', 'URANIUM'
            )
                THEN 'Commodities'

                /* ===== Forex ===== */
            WHEN
                sym IN (
                    'USD'
                    , 'EUR'
                    , 'JPY'
                    , 'GBP'
                    , 'AUD'
                    , 'CAD'
                    , 'CHF'
                    , 'CNY'
                    , 'HKD'
                    , 'SGD'
                )
                OR regexp_like(
                    sym, '^(USD|EUR|JPY|GBP|AUD|CAD|CHF|CNY|HKD|SGD)[A-Z]{3}$'
                )
                THEN 'Forex'

            /* ===== Indices ===== */
            WHEN
                sym IN (
                    'USA500'
                    , 'US500'
                    , 'SPX500'
                    , 'SP500'
                    , 'XYZ100'
                    , 'NDX'
                    , 'QQQ'
                    , 'NQ'
                    , 'SMALL2000'
                    , 'RUT'
                    , 'RTY'
                    , 'IWM'
                    , 'MAG7'
                    , 'DJI', 'DOW', 'YM', 'USTECH', 'USA100'
                )
                THEN 'Indices'

            /* ===== Thematic Baskets (sector-level, not individual stocks) ===== */
            WHEN
                sym IN (
                    'SEMIS', 'BIOTECH', 'NUCLEAR', 'DEFENSE', 'ROBOT'
                    , 'ENERGY', 'INFOTECH'
                )
                THEN 'Thematic'

            /* ===== Pre-IPO (private companies) ===== */
            WHEN
                sym IN ('OPENAI', 'ANTHROPIC', 'SPACEX')
                THEN 'Pre-IPO'

            /* ===== ETFs / Sector Funds ===== */
            WHEN
                sym IN (
                    'EWJ', 'EWY', 'KWEB', 'SEMI', 'URNM'
                    , 'USENERGY', 'USBOND', 'GLDMINE'
                )
                THEN 'ETFs'

            /* ===== Crypto Indices (PARA provider) ===== */
            WHEN
                sym IN ('BTCD', 'TOTAL2', 'OTHERS')
                THEN 'Crypto Indices'

            /* ===== Stablecoins ===== */
            WHEN
                sym IN (
                    'USDC'
                    , 'USDT'
                    , 'DAI'
                    , 'TUSD'
                    , 'FDUSD'
                    , 'PYUSD'
                    , 'GUSD'
                    , 'LUSD'
                    , 'FRAX'
                    , 'USDE', 'USDH', 'USDHL', 'USR', 'USDXL', 'USH'
                )
                OR regexp_like(sym, '^USD[A-Z0-9]{0,4}$')
                THEN 'Stablecoins'

            /* ===== Privacy Coins ===== */
            WHEN
                sym IN ('XMR', 'ZEC', 'SCR', 'FIRO', 'ZEN', 'ROSE')
                THEN 'Privacy Coin'

            /* ===== Oracle ===== */
            WHEN sym IN ('LINK', 'PYTH', 'TRB', 'UMA') THEN 'Oracle'

            /* ===== Bridge ===== */
            WHEN
                sym IN ('STG', 'AXL', 'OMNIX', 'BRIDGE', 'WORMHOLE')
                THEN 'Bridge'

            /* ===== DePIN ===== */
            WHEN
                sym IN ('FIL', 'AR', 'AKT', 'IO', 'GRASS', 'HEMI', 'HNT')
                THEN 'DePIN'

            /* ===== Gaming ===== */
            WHEN
                sym IN ('GALA', 'YGG', 'BIGTIME', 'PIXEL', 'ILV', 'NFT')
                THEN 'Gaming'

            /* ===== RWA ===== */
            WHEN sym IN ('ONDO', 'PROVE', 'THBILL') THEN 'RWA'

            /* ===== L1s ===== */
            WHEN sym IN (
                'BNB'
                , 'AVAX'
                , 'NEAR'
                , 'SUI'
                , 'SEI'
                , 'APT'
                , 'ATOM'
                , 'DOT'
                , 'TON'
                , 'ADA'
                , 'TRX'
                , 'ICP'
                , 'LTC'
                , 'BCH'
                , 'XLM'
                , 'XRP'
                , 'STX'
                , 'MINA'
                , 'CFX'
                , 'BERA'
                , 'HBAR'
                , 'ALGO'
                , 'EOS'
                , 'FTM'
                , 'EGLD'
                , 'VET'
                , 'INJ'
                , 'TIA'
                , 'KAS'
                , 'MONAD'
                , 'IP'
                , 'XPL'
            ) THEN 'L1'

            /* ===== L2s ===== */
            WHEN
                sym IN (
                    'OP', 'ARB', 'STRK', 'ZK', 'BLAST', 'LINEA', 'BASE', 'MNT'
                    , 'METIS', 'SCROLL', 'TAIKO', 'MODE', 'IMX', 'MATIC'
                )
                THEN 'L2'

            /* ===== DeFi ===== */
            WHEN sym IN (
                'AAVE', 'UNI', 'COMP', 'MKR', 'CRV', 'SNX', 'PENDLE', 'MORPHO'
                , 'LDO', 'RUNE', 'GMX', 'SUSHI', 'BAL', 'ENA', 'ETHFI', 'JUP'
                , 'RAY', 'DYDX', 'YFI', '1INCH', 'FXS', 'RPL', 'GRT', 'WLD'
                , 'DRIFT', 'ORCA', 'HUMA', 'USUAL', 'SKY', 'LIGHTER'
            ) THEN 'DeFi'

            /* ===== Memecoins ===== */
            WHEN sym IN (
                'DOGE'
                , 'FARTCOIN'
                , 'kPEPE'
                , 'KPEPE'
                , '1000PEPE'
                , 'kSHIB'
                , 'KSHIB'
                , '1000SHIB', 'kBONK', 'KBONK', '1000BONK', 'CHILLGUY', 'WIF'
                , 'kFLOKI', 'KFLOKI', 'kDOGS', 'KDOGS', 'PURR'
                , 'TRUMP'
                , 'MELANIA'
                , 'PENGU'
                , 'GOAT'
                , 'VINE'
                , 'BOME'
                , 'HMSTR'
                , 'GRIFFAIN'
                , 'ANIME'
                , 'POPCAT', 'MEME', 'MEW', 'TURBO', 'PUMP', 'BRETT', 'MOG'
                , 'SPX', 'NEIRO', 'MOTHER', 'PNUT', 'SLERF', 'MYRO', 'GIGA'
                , 'SIGMA', 'AI16Z', 'FWOG', 'MOODENG', 'DOGS', 'BONK'
                , 'PEPE', 'SHIB', 'FLOKI', 'BASED'
            ) THEN 'Memecoins'

            /* ===== AI / Compute ===== */
            WHEN sym IN (
                'RENDER', 'RNDR', 'TAO', 'FET', 'AIOZ'
                , 'VIRTUAL', 'KAITO', 'COOKIE', 'ALCH', 'ZEREBRO'
            ) THEN 'AI'

            /* ===== Korea Stocks ===== */
            WHEN sym IN ('SMSN', 'HYUNDAI', 'SKHX')
                THEN 'Korea Stocks'

            /* ===== China Stocks ===== */
            WHEN sym IN ('BABA')
                THEN 'China Stocks'

            /* ===== Taiwan Stocks ===== */
            WHEN sym IN ('TSM')
                THEN 'Taiwan Stocks'

            /* ===== HIP-3 Equities (remaining US stocks after all other categories) ===== */
            WHEN namespace_u IN ('XYZ', 'VNTL', 'FLX', 'KM', 'CASH', 'PARA')
                THEN 'Equities'

            ELSE 'Others'
        END AS token_grouped
    FROM final
)

, combined_data_by_token_group AS (
    SELECT
        date
        , coalesce(token_grouped, 'Others') AS token_type
        , sum(spot_volume) AS spot_volume
        , sum(perp_volume) AS perp_volume
        , sum(open_interest) AS open_interest
        , sum(trades) AS perp_txns
        , max(total_unique_traders) AS perp_dau
        , sum(liquidation) AS liquidation
    FROM combined_data
    LEFT JOIN token_groups ON combined_data.token = token_groups.token
    GROUP BY date, token_type
)

SELECT
    date
    , token_type
    , spot_volume
    , perp_volume
    , open_interest
    , perp_txns
    , perp_dau
    , liquidation AS perp_liquidation
FROM combined_data_by_token_group
ORDER BY date, token_type
