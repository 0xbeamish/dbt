{{
    config(
        materialized="table",
        snowflake_warehouse="TRADEXYZ",
    )
}}

{# Per-market classification for TradeXYZ markets.
   Maps each base_asset_clean to (asset_class, hours_id, underlying_ticker).
   Powers asset-class-aware session-bucketing in fact_tradexyz_session_volume.
   Single point of truth for tradexyz-specific classification until the canonical
   dim_perp_market lands.

   hours_id values:
     us_equity     - NYSE/NASDAQ cash equity, RTH 9:30-16:00 ET (DST-aware via TZ conversion)
     asian_equity  - Tokyo/Seoul/HK/Taipei primary listings, broad 00:00-08:00 UTC weekdays
     globex_24x5   - Indices futures, commodities, FX: Sun 22:00 UTC -> Fri 22:00 UTC
     crypto_24x7   - Always open
     unknown_hours - Catch-all for symbols not yet in any explicit list. Surfaces
                     via the accepted_values warn test on hours_id.
#}

{# Single source of truth for the US-equity-style symbol list.
   Used in three places below:
   - asset_class -> 'Equities'
   - hours_id    -> 'us_equity'
   - underlying_ticker -> UPPER(symbol)
   Includes US single-stock perps + US-listed Chinese ADRs (BABA/NIO/JD/...).
   Asian-primary listings (SMSN/TOYOTA/...) are explicitly NOT in this list:
   they get asset_class='Equities' / hours_id='asian_equity' via separate
   branches and underlying_ticker=NULL (no row in PROD.FACT_EQUITIES_PRICE).
#}
{% set us_equity_symbols = [
    'NVDA', 'TSLA', 'AMZN', 'GOOGL', 'GOOG', 'META', 'MSFT',
    'AAPL', 'NFLX', 'CRWV',
    'HOOD', 'COIN', 'CRCL', 'SQ', 'PYPL', 'MSTR', 'AFRM', 'SOFI', 'UPST',
    'AMD', 'MU', 'INTC', 'TSM', 'AVGO', 'QCOM', 'ASML',
    'LRCX', 'AMAT', 'KLAC', 'SNDK', 'WDC', 'SKHX',
    'ORCL', 'PLTR', 'CRM', 'ADBE', 'SNOW', 'NOW',
    'PANW', 'CRWD', 'ZS', 'DDOG', 'NET',
    'COST', 'LLY', 'RIVN', 'LCID', 'UBER', 'ABNB',
    'DIS', 'NKE', 'SBUX', 'MCD',
    'BABA', 'NIO', 'JD', 'BIDU', 'PDD', 'XPEV',
    'LI', 'BILI', 'TME', 'NTES', 'TAL', 'EDU',
    'VNET', 'MNSO', 'YUMC', 'ZTO', 'QFIN', 'FINV', 'TIGR', 'FUTU',
    'V', 'MA', 'JPM', 'BAC', 'GS', 'MS', 'WFC',
    'C', 'AXP', 'BLK', 'SCHW',
    'UNH', 'PFE', 'JNJ', 'ABBV', 'MRK', 'TMO', 'ABT',
    'BMY', 'GILD', 'VRTX', 'REGN', 'MRNA', 'ISRG',
    'XOM', 'CVX', 'COP', 'SLB', 'EOG', 'OXY', 'MPC', 'VLO', 'PSX',
    'RTX', 'LMT', 'GD', 'NOC', 'BA', 'IP', 'CAT', 'DE', 'MMM'
] %}
{% set us_equity_in_list = "'" ~ us_equity_symbols | join("', '") ~ "'" %}

{# Asian-primary equity listings (TSE / KRX / HKEX). Fall through to
   asian_equity hours_id; underlying_ticker stays NULL because they have
   no row in PROD.FACT_EQUITIES_PRICE (US-listing-keyed). #}
{% set asian_primary_symbols = [
    'SMSN', 'HYUNDAI', 'TOYOTA', 'SONY', 'SOFTBANK', 'NINTENDO'
] %}
{% set asian_primary_in_list = "'" ~ asian_primary_symbols | join("', '") ~ "'" %}

{# Indices / equity-basket perps. #}
{% set indices_symbols = [
    'USA500', 'US500', 'SPX500', 'SP500',
    'USTECH', 'XYZ100', 'NDX', 'QQQ', 'NQ',
    'SMALL2000', 'RUT', 'RTY', 'IWM',
    'MAG7', 'SEMIS', 'INFOTECH', 'DEFENSE', 'BIOTECH',
    'ENERGY', 'NUCLEAR', 'ROBOT',
    'DJI', 'DOW', 'YM',
    'JP225', 'KR200', 'HK50', 'CN50', 'EU50', 'STOXX50',
    'EWJ', 'EWY', 'KWEB', 'SEMI', 'LIT', 'USBOND', 'URNM'
] %}
{% set indices_in_list = "'" ~ indices_symbols | join("', '") ~ "'" %}

{# Commodities (metals + energy + agri). #}
{% set commodities_symbols = [
    'GOLD', 'SILVER', 'COPPER', 'PLATINUM', 'PALLADIUM',
    'ALUMINIUM', 'ALUMINUM', 'XAU', 'XAG', 'HG',
    'OIL', 'CL', 'NATGAS', 'USOIL', 'USENERGY',
    'WTI', 'BRENT', 'NG', 'CRUDE', 'BRENTOIL',
    'URANIUM', 'URA', 'GLDMINE',
    'CORN', 'WHEAT', 'SOYBEAN'
] %}
{% set commodities_in_list = "'" ~ commodities_symbols | join("', '") ~ "'" %}

{# FX (G10 + selected EM crosses). #}
{% set fx_symbols = [
    'EUR', 'JPY', 'GBP', 'AUD', 'CAD', 'CHF',
    'CNY', 'HKD', 'SGD', 'NZD', 'MXN', 'ZAR'
] %}
{% set fx_in_list = "'" ~ fx_symbols | join("', '") ~ "'" %}

{# Crypto. Tiny set today; expand here when xyz: lists more crypto perps. #}
{% set crypto_symbols = ['BTC', 'ETH', 'SOL', 'HYPE'] %}
{% set crypto_in_list = "'" ~ crypto_symbols | join("', '") ~ "'" %}

{# FX compound-pair prefix patterns. Catches EURJPY, USDCAD, GBPNZD, etc. that
   aren't in the explicit fx_symbols list. Used in BOTH the asset_class and
   hours_id CASE expressions — defining the prefix list once prevents drift
   (the same class of bug that the explicit-Equities-branch fix was correcting). #}
{% set fx_prefixes = ['EUR', 'USD', 'GBP', 'JPY'] %}
{%- set fx_like_clause %}{% for p in fx_prefixes %}UPPER(symbol) LIKE '{{ p }}%'{% if not loop.last %} OR {% endif %}{% endfor %}{% endset -%}

WITH symbols AS (
    -- Source from raw trades so a brand-new market gets classified the same
    -- day it lists rather than waiting for a manual seed update. SELECT DISTINCT
    -- collapses the result to ~50 rows regardless of input cardinality.
    --
    -- Bounded by the tradexyz launch-date floor (2025-10-13) — no xyz:%
    -- trades exist before that, so the floor is a free pruning hint to
    -- Snowflake clustering on fact_hyperliquid_perp_trades. AVOID a rolling
    -- lookback (e.g. -90 days); that would silently strip classification
    -- for symbols inactive >90 days ago, dropping their hours_id to NULL
    -- and mis-bucketing historical volume on full-refresh of session_volume.
    SELECT DISTINCT SPLIT_PART(base_asset, ':', 2) AS symbol
    FROM {{ ref('fact_hyperliquid_perp_trades') }}
    WHERE base_asset ILIKE 'xyz:%'
        AND trade_timestamp::date >= '2025-10-13'
)

SELECT
    symbol

    , CASE
        -- Indices / equity-basket perps (cash + futures-tracking)
        WHEN UPPER(symbol) IN ({{ indices_in_list }}) THEN 'Indices'

        -- Commodities (metals + energy + agri)
        WHEN UPPER(symbol) IN ({{ commodities_in_list }}) THEN 'Commodities'

        -- FX (G10 + selected EM)
        WHEN UPPER(symbol) IN ({{ fx_in_list }}) THEN 'FX'
        -- Compound currency pairs (EURJPY, USDCAD, ...) — same prefix list
        -- as the hours_id CASE below.
        WHEN {{ fx_like_clause }} THEN 'FX'

        WHEN UPPER(symbol) IN ({{ crypto_in_list }}) THEN 'Crypto'

        -- US single-stock equity perps + US-listed Chinese ADRs (NVDA, TSLA, BABA, ...).
        -- Same canonical list reused for hours_id and underlying_ticker below.
        WHEN UPPER(symbol) IN ({{ us_equity_in_list }}) THEN 'Equities'

        -- Asian-primary equity perps (TSE/KRX/HKEX-listed: SMSN, TOYOTA, ...)
        WHEN UPPER(symbol) IN ({{ asian_primary_in_list }}) THEN 'Equities'

        -- Catch-all bucket. Today, every active xyz: symbol falls into one of the
        -- explicit buckets above, so 'Other' should be empty. A non-empty 'Other'
        -- bucket is the alarm: a new listing has appeared with no classification.
        -- The accepted_values test in __tradexyz__schema.yml fires a warn when
        -- this happens; consumers of equities_*_volume / indices_*_volume etc.
        -- get correct numbers by construction (anything not classified does NOT
        -- silently slip into Equities) instead of mis-attributed buckets.
        ELSE 'Other'
    END AS asset_class

    -- hours_id — which market-hours window applies. Drives the
    -- session-bucket logic in fact_tradexyz_session_volume.
    , CASE
        WHEN UPPER(symbol) IN ({{ crypto_in_list }}) THEN 'crypto_24x7'

        -- Truly non-US-listed primary equities. Trading happens on
        -- TSE/KRX/HKEX during their local hours; ADRs are not the
        -- primary global price source for these names.
        WHEN UPPER(symbol) IN ({{ asian_primary_in_list }}) THEN 'asian_equity'

        -- Indices / Commodities / FX trade as Globex 24/5 futures-style.
        -- Foreign-equity index/ETF perps (EWJ, EWY, KWEB, JP225, KR200, etc.)
        -- get globex_24x5 too because they trade as futures-like products
        -- on TradeXYZ even when the underlying ETF/index has narrower hours.
        WHEN UPPER(symbol) IN (
            {{ indices_in_list }},
            {{ commodities_in_list }},
            {{ fx_in_list }}
        ) THEN 'globex_24x5'
        -- Compound currency pairs — same prefix list as the asset_class CASE above.
        WHEN {{ fx_like_clause }} THEN 'globex_24x5'

        -- US single-stock equity perps + US-listed Chinese ADRs.
        -- Same canonical list as the asset_class branch above; ADRs trade
        -- primarily during NYSE RTH so they get us_equity (not asian_equity).
        WHEN UPPER(symbol) IN ({{ us_equity_in_list }}) THEN 'us_equity'

        -- Catch-all bucket — explicit unknown rather than defaulting to us_equity.
        -- Reason: a previously-undefaulted ELSE 'us_equity' silently bucketed any
        -- new listing's volume as "underlying_closed when NYSE shut", which is
        -- correct for US equities but corrupts numbers for non-equity new listings
        -- (e.g. a future xyz:DOGE crypto would silently land in equities_closed).
        -- 'unknown_hours' makes those trades visible in the session_bucket = 'closed'
        -- bucket but excluded from any per-class aggregation. Listings of new US
        -- equities still need to be added to the explicit list above to flow into
        -- equities_open / equities_closed columns.
        ELSE 'unknown_hours'
    END
        AS hours_id

        -- Underlying ticker for equity perps. NULL for non-equity. Used for future
        -- basis-to-spot joins to GOLD.EQUITIES.GOLD_EQUITIES_PRICE_HISTORICAL_DATA.
    , CASE
        WHEN UPPER(symbol) IN ({{ us_equity_in_list }}) THEN UPPER(symbol)
        -- Asian-primary listings (SMSN, HYUNDAI, TOYOTA, SONY, SOFTBANK, NINTENDO)
        -- intentionally fall through to NULL: their primary listing is on TSE/KRX,
        -- not US exchanges, so they have no row in PROD.FACT_EQUITIES_PRICE.
        -- Setting underlying_ticker to NULL prevents silent join misses downstream.
    END AS underlying_ticker

FROM symbols
