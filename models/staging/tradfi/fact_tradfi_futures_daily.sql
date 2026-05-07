{{
    config(
        materialized="incremental",
        snowflake_warehouse="TRADFI",
        unique_key=["date", "yfinance_symbol"],
        incremental_strategy="merge",
        on_schema_change="append_new_columns",
    )
}}

{# Daily TradFi futures volumes — generic comp benchmark, not coupled to any
   specific perp DEX.

   Sources from DLT_LANDING.tradfi_futures_volumes.raw_yfinance_ohlcv (landed by
   modal-pipelines/pipelines/tradfi_futures_volumes.py daily at 22:30 UTC) and
   joins dim_tradfi_futures_contracts_seed for multiplier + asset-class metadata.

   Computes USD notional traded per (date, contract):

       usd_notional = close * volume_contracts * contract_multiplier

   Coverage as of 2026-05: 14 contracts spanning Metals (5), Energy (3),
   Equity Index (4), FX (2). The cross-venue mapping (which xyz:/dydx:/aevo:
   perp corresponds to which yfinance_symbol) lives in venue-specific seeds
   like dim_tradexyz_tradfi_comp_mapping_seed — consumers JOIN through those
   when they want to compute share-of-notional metrics.
#}

WITH raw_ohlcv AS (
    SELECT
        date::date AS date,
        yfinance_symbol,
        open,
        high,
        low,
        close,
        volume_contracts,
        snapshot_timestamp
    FROM {{ source('dlt_landing_tradfi_futures', 'raw_yfinance_ohlcv') }}
    {% if is_incremental() %}
        -- 7-day lookback merge — yfinance occasionally back-corrects volume
        -- on T+1/T+2 settlement. Wider than fact_tradexyz_session_volume's
        -- watermark because TradFi data lands 1-2 days after the trade date,
        -- not real-time. Full-refresh rescans entire history.
        WHERE date::date >= (
            SELECT DATEADD('day', -7, MAX(date)) FROM {{ this }}
        )
    {% endif %}
)

, with_metadata AS (
    SELECT
        r.date,
        r.yfinance_symbol,
        d.contract_name,
        d.underlying,
        d.exchange,
        d.asset_class,
        d.sub_class,
        d.contract_multiplier,
        d.multiplier_units,
        r.open,
        r.high,
        r.low,
        r.close,
        r.volume_contracts,
        -- USD notional traded that day. Comparable across venues / consumers
        -- via SUM(volume × multiplier × close); same units as any leveraged-
        -- derivatives notional, not spot share-trading notional.
        r.close * r.volume_contracts * d.contract_multiplier AS usd_notional,
        r.snapshot_timestamp
    FROM raw_ohlcv AS r
    INNER JOIN {{ ref('dim_tradfi_futures_contracts_seed') }} AS d
        ON r.yfinance_symbol = d.yfinance_symbol
)

SELECT
    date,
    yfinance_symbol,
    contract_name,
    underlying,
    exchange,
    asset_class,
    sub_class,
    contract_multiplier,
    multiplier_units,
    open,
    high,
    low,
    close,
    volume_contracts,
    usd_notional,
    snapshot_timestamp
FROM with_metadata
