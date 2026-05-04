{{
    config(
        snowflake_warehouse="PRODUCT_ANALYTICS"
    )
}}

{#
    Cross-project source dependency check.

    stg_equities_classified_source_data inner-joins to
    GOLD.EQUITIES.DIM_EQUITY_COMPANIES (which is materialized by the nextgen_dbt
    project, OUTSIDE this project's control). If that dim table is renamed,
    restructured, or accidentally truncated upstream, our inner join silently
    returns 0 rows and downstream flag tables become empty without any error.

    This test asserts the equities ticker universe is at least 100. The current
    expected size is ~420 tickers. The threshold is set to 100 — well below the
    expected size but well above any "silently broken" state — so it fails
    LOUDLY when the upstream dim is truly missing or truncated, while not
    being noisy on minor day-over-day churn.

    Returns rows on failure (dbt convention: 0 rows = pass).
#}

SELECT
    COUNT(DISTINCT entity_id) AS distinct_tickers,
    'equities ticker universe below threshold of 100 — possible cross-project dim breakage' AS reason
FROM {{ ref('stg_equities_classified_source_data') }}
HAVING COUNT(DISTINCT entity_id) < 100
