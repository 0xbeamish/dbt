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

/*
  HL metrics rolled up by token_type.

  Refactored 2026-05-07 — the inline 511-line classification CASE statement
  is now centralised in `dim_perp_tokens` (a seed-driven dim that will scale
  to all perp venues). This model becomes a JOIN: the upstream `combined_data`
  CTE (which unions perp + spot + OI + DAU + txns + liquidation per
  (date, token)) is preserved verbatim; only the classification step changes.

  Output schema is byte-identical to the previous version. Equivalence is
  proven via `analyses/perp_tokens_dim_equivalence_check.sql`.
*/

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
        , upper(symbol) AS token
    FROM {{ ref('fact_hyperliquid_oi_and_funding') }}
    WHERE symbol NOT LIKE '%:%'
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

/*
  HL-specific canonicalisation: strip namespace prefix (split on ':'),
  strip trailing digits, then second-pass U-prefix strip. Produces a
  `canonical_sym` that joins to the venue-agnostic `dim_perp_tokens.symbol`.
  HIP-3 markets keep their `namespace_u` for the deployer-namespace
  fallback rules below.
*/
, hl_canonicalized AS (
    -- Defensive UPPER() — combined_data.token comes from upstream CTEs
    -- that already apply upper(), but the legacy `token_groups` CTE
    -- applied upper() defensively here too. Preserve that to handle any
    -- source that emits mixed-case (Flipside, kPEPE-style raw forms).
    SELECT
        cd.*
        , CASE
            WHEN position(':' IN upper(cd.token)) > 0
                THEN split_part(upper(cd.token), ':', 1)
        END AS namespace_u
        , CASE
            WHEN position(':' IN upper(cd.token)) > 0
                THEN trim(split_part(upper(cd.token), ':', 2))
            ELSE regexp_replace(upper(cd.token), '[0-9]+$', '')
        END AS sym_no_suffix
    FROM combined_data AS cd
)

, hl_canonical_with_sym AS (
    SELECT
        c.*
        , CASE
            WHEN sym_no_suffix IN (
                'UBTC', 'UETH', 'USOL', 'UAVAX', 'UBNB', 'UATOM',
                'UDOGE', 'UBONK', 'UMON', 'UPUMP', 'UXPL', 'UFART', 'UENA'
            )
                THEN substr(sym_no_suffix, 2)
            ELSE sym_no_suffix
        END AS canonical_sym
    FROM hl_canonicalized AS c
)

, hl_classified AS (
    SELECT
        cs.date
        , cs.spot_volume
        , cs.perp_volume
        , cs.open_interest
        , cs.trades
        , cs.total_unique_traders
        , cs.liquidation
        , COALESCE(
            dim.token_type,
            {{ classify_perp_token_fallback(
                'cs.canonical_sym',
                'cs.namespace_u'
            ) }}
        ) AS token_type
    FROM hl_canonical_with_sym AS cs
    LEFT JOIN {{ ref('dim_perp_tokens') }} AS dim
        ON dim.symbol = cs.canonical_sym
)

, combined_data_by_token_group AS (
    SELECT
        date
        , token_type
        , sum(spot_volume) AS spot_volume
        , sum(perp_volume) AS perp_volume
        , sum(open_interest) AS open_interest
        , sum(trades) AS perp_txns
        , max(total_unique_traders) AS perp_dau
        , sum(liquidation) AS liquidation
    FROM hl_classified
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
