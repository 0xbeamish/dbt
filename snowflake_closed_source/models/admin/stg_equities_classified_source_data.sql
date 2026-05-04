{{
    config(
        materialized="view",
        schema="core",
        database="COMMON",
        snowflake_warehouse="PRODUCT_ANALYTICS"
    )
}}

{#
    Equities source for the insights flag system.

    Pulls quarterly financial metrics from GOLD.EQUITIES, scoped to Artemis-tracked
    tickers via DIM_EQUITY_COMPANIES, deduped to the latest restatement per fiscal
    period.

    Grain: (ticker, metric_name, fiscal_year, fiscal_period) — 1 row per quarterly value.
    Period anchor: DATE_TRUNC('quarter', PERIOD_END_DATE).

    metric_type='snapshot' is decorative: equities are at quarterly grain and the
    new detect_equity_* macros do not read this column. It is set to a non-null
    value for schema compatibility with crypto rows in agg_trend_period_data and
    downstream flag tables.
#}

WITH

raw_equities AS (
    SELECT
        TICKER,
        ARTEMIS_METRIC,
        VALUE,
        REPORT_DATE,
        PERIOD_END_DATE,
        FISCAL_YEAR,
        FISCAL_PERIOD
    FROM {{ source('GOLD_EQUITIES', 'FACT_EQUITIES_INTERNAL_FINANCIAL_METRICS') }}
    WHERE FISCAL_PERIOD IN ('Q1', 'Q2', 'Q3', 'Q4')
      AND VALUE IS NOT NULL
      AND PERIOD_END_DATE IS NOT NULL
      AND PERIOD_END_DATE <= CURRENT_DATE()
      {# Excludes forward-period rows (derivatives notional, pending acquisitions,
         contingent considerations) whose REPORT_DATE is in the past but
         PERIOD_END_DATE is in the future. Without this filter, those rows would
         spuriously become the "latest reported quarter" for affected tickers and
         silence flags on their actually-reported most-recent fiscal quarter. #}
      {# TODO(equities-insights v2): TEMPORARY metric allowlist.
         Restricts the equities flag system to a curated set of analyst-priority
         metrics until a more permanent allowlist mechanism (e.g., a seed file or
         downstream filter) replaces it. Without this filter the flag tables
         contain ~55k ATH rows of mostly-noisy XBRL fundamentals; with it, the
         tables are bounded to the metrics the user-facing UI actually surfaces.
         Remove this entire IN clause when an explicit allowlist seed is added. #}
      AND ARTEMIS_METRIC IN (
          'total_revenue',
          'gross_profit',
          'sales_and_marketing_expense',
          'ebitda',
          'r_and_d_expenses',
          'free_cash_flow',
          'non_gaap_net_income',
          'net_income',
          'deferred_revenue',
          'cash_and_equivalents',
          'capex',
          'annual_recurring_revenue',
          'cost_of_goods_sold',
          'stock_based_compensation',
          'subscription_services_revenue'
      )
),

artemis_tickers AS (
    SELECT DISTINCT TICKER
    FROM {{ source('GOLD_EQUITIES', 'DIM_EQUITY_COMPANIES') }}
),

scoped AS (
    SELECT r.*
    FROM raw_equities r
    INNER JOIN artemis_tickers t ON r.TICKER = t.TICKER
),

deduped AS (
    SELECT *
    FROM scoped
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY TICKER, ARTEMIS_METRIC, FISCAL_YEAR, FISCAL_PERIOD
        ORDER BY REPORT_DATE DESC NULLS LAST
    ) = 1
    {# NULLS LAST is critical: Snowflake's default DESC sort places NULLs first,
       which would let a derived/null-report-date row beat a real filing date.
       ~36% of source rows have NULL REPORT_DATE (Q4 derivations from
       silver_derived_q4 + Q1-Q3 derivations from silver_derived_ratios), so
       this misordering would affect a large fraction of dedup decisions. #}
)

SELECT
    {{ equity_domain() }}                            AS domain,
    TICKER                                           AS entity_id,
    ARTEMIS_METRIC                                   AS metric_name,
    {{ equity_metric_type() }}                       AS metric_type,
    {{ equity_default_unit() }}                      AS unit,
    DATE_TRUNC('quarter', PERIOD_END_DATE)::DATE     AS period_start,
    PERIOD_END_DATE                                  AS period_end_date,
    VALUE                                            AS period_value,
    {{ equity_horizon() }}                           AS horizon,
    FISCAL_YEAR                                      AS fiscal_year,
    FISCAL_PERIOD                                    AS fiscal_period,
    REPORT_DATE                                      AS report_date
FROM deduped
