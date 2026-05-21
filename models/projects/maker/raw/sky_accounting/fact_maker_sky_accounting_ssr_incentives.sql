{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

SELECT 
    ts,
    hash,
    code AS account_id,
    value,
    token,
    descriptor,
    ilk
FROM {{ ref('fact_maker_ssr_interest_accruals') }}

UNION ALL

SELECT 
    ts,
    hash,
    code AS account_id,
    value,
    token,
    descriptor,
    CAST(NULL AS VARCHAR) AS ilk
FROM {{ ref('fact_maker_usds_conversions') }}

UNION ALL

SELECT 
    ts,
    hash,
    code AS account_id,
    value,
    token,
    descriptor,
    CAST(NULL AS VARCHAR) AS ilk
FROM {{ ref('fact_maker_ssr_deposits_withdraws') }}

UNION ALL

SELECT 
    ts,
    hash,
    code AS account_id,
    value,
    token,
    descriptor,
    CAST(NULL AS VARCHAR) AS ilk
FROM {{ ref('fact_maker_subdao_revenue') }}

UNION ALL

SELECT 
    ts,
    hash,
    code AS account_id,
    value,
    token,
    descriptor,
    ilk
FROM {{ ref('fact_maker_sky_burns_staking') }}