{{
    config(
        materialized="table",
        database="RESULTS",
        snowflake_warehouse="TRADFI",
        schema="EZ_METRICS_BY_DIMENSION",
        alias="ez_tradfi_metrics_by_token_type",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{# group="ez_metrics" — kept consistent with ez_tradexyz_metrics_by_token_type
   so Dagster pipeline ordering puts both on the same rung. #}

{# Per-(date, token_type) TradFi futures metrics rollup.

   Symmetric with ez_tradexyz_metrics_by_token_type — same column names where
   the metric concept exists on both sides (volume, txns), enabling the
   gokustats catalog adapter to register them as apples-to-apples cross-venue
   metrics. Consumers can then chart `volume` for token_type='Indices' from
   both ez tables on the same axis without renaming.

   token_type sourced from fact_tradfi_futures_daily.asset_class (Indices /
   Commodities / FX). Coverage is bounded by what TradFi futures we ingest:
   no Equities (no single-stock futures) and no Crypto (those would be CME
   Bitcoin / Ether futures — not in scope today).
#}

SELECT
    date,
    asset_class AS token_type,
    -- Symmetric with ez_tradexyz_metrics_by_token_type
    SUM(usd_notional) AS volume,
    SUM(volume_contracts) AS txns
    -- No DAU / fees / revenue / open_interest on the tradfi side: yfinance
    -- doesn't expose per-user / per-account data, exchange fees aren't
    -- broken out, and OI from yfinance is unreliable + frequently NULL.
FROM {{ ref('fact_tradfi_futures_daily') }}
WHERE usd_notional IS NOT NULL
    AND asset_class IN ('Indices', 'Commodities', 'FX')
GROUP BY 1, 2
