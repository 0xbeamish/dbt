{{
    config(
        materialized="incremental",
        snowflake_warehouse="TRADEXYZ",
        unique_key="date",
        incremental_strategy="merge",
        on_schema_change="append_new_columns",
    )
}}

{# Daily TradeXYZ volume bucketed along three orthogonal axes:

   1. session_bucket — "is the underlying market open right now?" The honest
      asset-class-aware definition. Hours_id-driven via fact_tradexyz_market_classification:
        crypto_24x7    -> always underlying_open
        us_equity      -> NYSE RTH, 9:30-16:00 ET (DST-aware via TZ conversion).
                          NYSE holidays bucket as underlying_closed regardless of
                          hour. NYSE early-close days (per dim_us_market_holidays_seed
                          is_early_close: July 3, Black Friday, Christmas Eve when on
                          a normal weekday) bucket as underlying_closed after 13:00 ET.
        asian_equity   -> 00:00-08:00 UTC weekdays (broad TSE/KRX/HKEX/TWSE/SSE
                          overlap window; lunch breaks ignored).
        globex_24x5    -> Sun 22:00 UTC -> Fri 22:00 UTC (CME/ICE/Globex futures-style).
                          NYSE full-close holidays (Christmas, New Year, Thanksgiving)
                          ALSO close Globex; bucketed as underlying_closed regardless
                          of hour. Half-day holidays affecting Globex aren't modeled —
                          those are CME-specific calendar rules; defer to v2.

   2. dow_bucket — UTC weekday vs weekend. Simple, unambiguous, used for the
      cross-perp comparison chart.

   3. tradfi_rth_bucket — naive "is NYSE in RTH?" applied to ALL trades regardless
      of asset_class, holiday-aware. Useful only as a comparator next to the
      asset-class-aware session_bucket — the gap between the two is the 24/7 thesis.

   All notionals are SUM(price * size) / 2. fact_hyperliquid_perp_trades records
   both sides of every trade as separate rows; dividing by 2 yields actual
   traded notional and matches the convention used by the existing
   weekend_perp_volume column on ez_tradexyz_metrics.

   Freshness watermark: a date is included only if it has at least one trade
   after 22:00 UTC, ensuring data is loaded through end-of-day. This excludes
   the current incomplete day and any day where the source ETL has not caught
   up — preventing artifacts like "100% closed_pct on a partial Thursday."

   Incremental: 7-day lookback merge on date. Late Yahoo corrections /
   delayed source ETL reconcile naturally. Full-refresh rescans entire history.
#}

{# Single-scan refactor: previously this model scanned fact_hyperliquid_perp_trades
   twice — once in `dates_with_late_trades` to compute a freshness watermark,
   then again in `classified_trades` filtered by `IN (SELECT date ...)`. Snowflake
   does not deduplicate the two scans on a 66B-row source. The window-function
   approach below computes the watermark in-stream and filters in a wrapper. #}
WITH classified_trades AS (
    SELECT
        t.trade_timestamp,
        t.trade_timestamp::date AS date,
        t.price,
        t.size,
        c.asset_class,
        c.hours_id,
        CONVERT_TIMEZONE('UTC', 'America/New_York', t.trade_timestamp)::time AS time_ny,
        DAYOFWEEKISO(t.trade_timestamp) AS dow_iso,
        HOUR(t.trade_timestamp) AS hour_utc,
        CONVERT_TIMEZONE('UTC', 'America/New_York', t.trade_timestamp) AS ts_ny,
        -- Chicago time for CME Globex weekly window. Using a fixed UTC hour
        -- mis-bucketed Sunday-reopen / Friday-close trades by 1 hour every
        -- US winter (CST = UTC-6 vs the CDT = UTC-5 the previous code assumed).
        CONVERT_TIMEZONE('UTC', 'America/Chicago', t.trade_timestamp)::time AS time_chi,
        DAYOFWEEKISO(CONVERT_TIMEZONE('UTC', 'America/Chicago', t.trade_timestamp)) AS dow_chi,
        -- Per-day max-hour for the freshness watermark: include the date only if
        -- it has at least one trade after 22:00 UTC. Computed once over the same
        -- scan instead of a separate dates_with_late_trades CTE.
        MAX(HOUR(t.trade_timestamp)) OVER (PARTITION BY t.trade_timestamp::date) AS max_hour_of_day
    FROM {{ ref('fact_hyperliquid_perp_trades') }} AS t
    LEFT JOIN {{ ref('fact_tradexyz_market_classification') }} AS c
        ON SPLIT_PART(t.base_asset, ':', 2) = c.symbol
    WHERE t.base_asset ILIKE 'xyz:%'
        {% if is_incremental() %}
            AND t.trade_timestamp::date >= (
                SELECT DATEADD('day', -7, MAX(date)) FROM {{ this }}
            )
        {% endif %}
)

, with_holiday_flag AS (
    SELECT
        ct.* EXCLUDE (max_hour_of_day),
        h.is_full_close AS is_us_holiday_full_close,
        h.is_early_close AS is_us_holiday_early_close
    FROM classified_trades AS ct
    LEFT JOIN {{ ref('dim_us_market_holidays_seed') }} AS h
        ON ts_ny::date = h.date
    -- Freshness watermark: only emit dates with at least one post-22:00 UTC
    -- trade. Excludes the current incomplete day and any day where source
    -- ETL hasn't loaded through end-of-day.
    WHERE ct.max_hour_of_day >= 22
)

, with_buckets AS (
    SELECT
        date,
        price,
        size,
        asset_class,
        hours_id,

        CASE
            WHEN hours_id = 'crypto_24x7'
                THEN 'underlying_open'

            WHEN hours_id = 'us_equity' THEN
                CASE
                    -- NYSE full-close holiday: closed all day
                    WHEN COALESCE(is_us_holiday_full_close, FALSE)
                        THEN 'underlying_closed'
                    -- NYSE early-close day: open 09:30-13:00 ET, closed after 13:00 ET
                    WHEN COALESCE(is_us_holiday_early_close, FALSE)
                         AND DAYOFWEEKISO(ts_ny) BETWEEN 1 AND 5
                         AND time_ny >= '09:30:00'::time
                         AND time_ny < '13:00:00'::time
                        THEN 'underlying_open'
                    WHEN COALESCE(is_us_holiday_early_close, FALSE)
                        THEN 'underlying_closed'
                    -- Regular NYSE RTH: 9:30-16:00 ET, weekdays only
                    WHEN DAYOFWEEKISO(ts_ny) BETWEEN 1 AND 5
                         AND time_ny >= '09:30:00'::time
                         AND time_ny < '16:00:00'::time
                        THEN 'underlying_open'
                    ELSE 'underlying_closed'
                END

            WHEN hours_id = 'asian_equity' THEN
                CASE
                    WHEN dow_iso BETWEEN 1 AND 5
                         AND hour_utc >= 0 AND hour_utc < 8
                        THEN 'underlying_open'
                    ELSE 'underlying_closed'
                END

            WHEN hours_id = 'globex_24x5' THEN
                CASE
                    -- CME Globex closes on NYSE full-close holidays (Christmas,
                    -- New Year, Thanksgiving). Bucket as closed regardless of hour.
                    WHEN COALESCE(is_us_holiday_full_close, FALSE)
                        THEN 'underlying_closed'
                    -- Chicago-local schedule (DST-aware):
                    -- Mon-Thu: open all day (Chicago weekday)
                    -- Fri: open until 16:00 CT
                    -- Sat: closed all day
                    -- Sun: open from 17:00 CT
                    WHEN dow_chi BETWEEN 1 AND 4
                        THEN 'underlying_open'
                    WHEN dow_chi = 5 AND time_chi < '16:00:00'::time
                        THEN 'underlying_open'
                    WHEN dow_chi = 7 AND time_chi >= '17:00:00'::time
                        THEN 'underlying_open'
                    ELSE 'underlying_closed'
                END

            ELSE 'underlying_closed'
        END AS session_bucket,

        CASE
            WHEN dow_iso BETWEEN 1 AND 5 THEN 'weekday'
            ELSE 'weekend'
        END AS dow_bucket,

        -- Naive TradFi-RTH: NYSE 9:30-16:00 ET, weekdays only, applied to ALL
        -- trades regardless of asset_class. Holiday-aware so the comparator is
        -- consistent with the asset-class-aware bucket. Useful as a counterfactual
        -- to underlying_open_volume — the gap is the 24/7 thesis.
        CASE
            WHEN COALESCE(is_us_holiday_full_close, FALSE) THEN 'ah'
            WHEN COALESCE(is_us_holiday_early_close, FALSE)
                 AND time_ny >= '13:00:00'::time
                THEN 'ah'
            WHEN DAYOFWEEKISO(ts_ny) BETWEEN 1 AND 5
                 AND time_ny >= '09:30:00'::time
                 AND time_ny < '16:00:00'::time
                THEN 'rth'
            ELSE 'ah'
        END AS tradfi_rth_bucket
    FROM with_holiday_flag
)

SELECT
    date,

    SUM(IFF(session_bucket = 'underlying_open',
            price * size, 0)) / 2 AS underlying_open_volume,
    SUM(IFF(session_bucket = 'underlying_closed',
            price * size, 0)) / 2 AS underlying_closed_volume,

    SUM(IFF(tradfi_rth_bucket = 'rth',
            price * size, 0)) / 2 AS tradfi_rth_volume,
    SUM(IFF(tradfi_rth_bucket = 'ah',
            price * size, 0)) / 2 AS tradfi_ah_volume,

    SUM(IFF(dow_bucket = 'weekday',
            price * size, 0)) / 2 AS weekday_volume,
    SUM(IFF(dow_bucket = 'weekend',
            price * size, 0)) / 2 AS weekend_volume_utc,

    -- Per-asset-class open / closed decomposition
    SUM(IFF(session_bucket = 'underlying_open' AND asset_class = 'Equities',
            price * size, 0)) / 2 AS equities_open_volume,
    SUM(IFF(session_bucket = 'underlying_closed' AND asset_class = 'Equities',
            price * size, 0)) / 2 AS equities_closed_volume,
    SUM(IFF(session_bucket = 'underlying_open' AND asset_class = 'Indices',
            price * size, 0)) / 2 AS indices_open_volume,
    SUM(IFF(session_bucket = 'underlying_closed' AND asset_class = 'Indices',
            price * size, 0)) / 2 AS indices_closed_volume,
    SUM(IFF(session_bucket = 'underlying_open' AND asset_class = 'Commodities',
            price * size, 0)) / 2 AS commodities_open_volume,
    SUM(IFF(session_bucket = 'underlying_closed' AND asset_class = 'Commodities',
            price * size, 0)) / 2 AS commodities_closed_volume,
    SUM(IFF(session_bucket = 'underlying_open' AND asset_class = 'FX',
            price * size, 0)) / 2 AS fx_open_volume,
    SUM(IFF(session_bucket = 'underlying_closed' AND asset_class = 'FX',
            price * size, 0)) / 2 AS fx_closed_volume,
    -- Crypto buckets — small today (BTC/ETH/SOL/HYPE) but added so the
    -- per-asset-class sum equals total_volume by construction. Without
    -- these, sum-of-per-class < total whenever any crypto perp trades.
    -- crypto_24x7 always buckets as underlying_open in session_volume,
    -- so crypto_closed_volume should always be 0; surfaced anyway for
    -- consistency with the other asset classes.
    SUM(IFF(session_bucket = 'underlying_open' AND asset_class = 'Crypto',
            price * size, 0)) / 2 AS crypto_open_volume,
    SUM(IFF(session_bucket = 'underlying_closed' AND asset_class = 'Crypto',
            price * size, 0)) / 2 AS crypto_closed_volume,

    SUM(price * size) / 2 AS total_volume

FROM with_buckets
GROUP BY 1
