{{ config(materialized="incremental", unique_key="date", tags=["stride"]) }}

{% set max_date = get_max_timestamp(this, 'date') %}

WITH distinct_dates AS (
    SELECT DISTINCT raw_date
    FROM {{ ref("fact_stride_transactions_silver_bigquery") }}
    {% if is_incremental() %}
        WHERE raw_date >= DATE_SUB(DATE('{{ max_date }}'), INTERVAL 1 DAY)
    {% endif %}
),

distinct_dates_for_rolling_active_address AS (
    SELECT DISTINCT raw_date, from_address
    FROM {{ ref("fact_stride_transactions_silver_bigquery") }}
    {% if is_incremental() %}
        WHERE raw_date >= DATE_SUB(DATE('{{ max_date }}'), INTERVAL 30 DAY)
    {% endif %}
),

rolling_mau AS (
    SELECT t1.raw_date, COUNT(DISTINCT t2.from_address) AS mau
    FROM distinct_dates t1
    JOIN distinct_dates_for_rolling_active_address t2
        ON t2.raw_date BETWEEN DATE_SUB(t1.raw_date, INTERVAL 29 DAY) AND t1.raw_date
    GROUP BY t1.raw_date
),

rolling_wau AS (
    SELECT t1.raw_date, COUNT(DISTINCT t2.from_address) AS wau
    FROM distinct_dates t1
    JOIN distinct_dates_for_rolling_active_address t2
        ON t2.raw_date BETWEEN DATE_SUB(t1.raw_date, INTERVAL 6 DAY) AND t1.raw_date
    GROUP BY t1.raw_date
)

SELECT 
    rolling_mau.raw_date AS date, 
    'stride' AS chain, 
    mau, 
    wau
FROM rolling_mau
LEFT JOIN rolling_wau USING (raw_date)
WHERE rolling_mau.raw_date < CURRENT_DATE()
ORDER BY date