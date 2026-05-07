{{
    config(
        materialized="table",
        database="RESULTS",
        snowflake_warehouse="TRADEXYZ",
        schema="EZ_METRICS_BY_DIMENSION",
        alias="ez_tradexyz_metrics_by_token_type",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{# Per-(date, token_type) TradeXYZ metrics rollup.

   Symmetric with ez_tradfi_metrics_by_token_type — same column names where
   the metric concept exists on both sides (volume, txns), so the gokustats
   catalog adapter can register them as comparable apples-to-apples metrics.
   Venue-specific extras (fees, revenue, open_interest) tail at the end;
   tradfi has no user-level data so those columns don't appear there.

   token_type sources from fact_tradexyz_market_classification.asset_class
   (renamed to match HIP-3 dimension naming and the matching tradfi model).

   DAU is intentionally OMITTED. perp_dau on fact_tradexyz_metrics is a
   distinct-trader count at the SYMBOL grain. Reducing it to the token_type
   grain via MAX or SUM both produce wrong numbers: MAX returns the
   single-most-active-symbol's headcount (undercounts the true class-level
   union); SUM double-counts traders active in multiple symbols of the
   same class. Computing token_type-level DAU correctly requires
   COUNT(DISTINCT from_address) over the raw trades table grouped by
   (date, asset_class) — adds another scan of the 66B-row source. If
   needed, add as a separate fact (fact_tradexyz_dau_by_token_type) so
   the cost is paid once and reused. Today: out of scope.
#}

{# Market deployer take rate. HIP-3 spec — TradeXYZ pays 50% of trading
   fees back to the deployer of each market. Codified here so updates to
   the take rate (or a per-deployer override) flow through both ez_tradexyz_metrics
   and ez_tradexyz_metrics_by_token_type without two-place edits. #}
{% set MARKET_DEPLOYER_TAKE_RATE = 0.50 %}

WITH classified_metrics AS (
    -- Show ALL token_types including 'Other' (the catch-all bucket from
    -- fact_tradexyz_market_classification). Filtering 'Other' out here would
    -- hide the alarm: if a new xyz: symbol slips past classification, its
    -- volume should be visible in the by-token-type rollup, not silently
    -- dropped. The accepted_values warn-test on classification.asset_class
    -- already fires; this surface lets dashboards see the volume directly.
    SELECT
        m.date,
        c.asset_class AS token_type,
        m.perp_volume,
        m.perp_txns,
        m.perp_fees,
        m.open_interest
    FROM {{ ref('fact_tradexyz_metrics') }} AS m
    INNER JOIN {{ ref('fact_tradexyz_market_classification') }} AS c
        ON m.symbol = c.symbol
)

SELECT
    date,
    token_type,
    -- Symmetric with ez_tradfi_metrics_by_token_type
    SUM(perp_volume) AS volume,
    SUM(perp_txns) AS txns,
    -- TradeXYZ-specific (no tradfi equivalent today)
    SUM(perp_fees) AS fees,
    SUM(perp_fees) * {{ MARKET_DEPLOYER_TAKE_RATE }} AS revenue,
    SUM(open_interest) AS open_interest
FROM classified_metrics
GROUP BY 1, 2
