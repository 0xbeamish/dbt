{{
    config(
        materialized="incremental",
        snowflake_warehouse="DEVELOPER",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        unique_key=["date"],
        sql_header="ALTER SESSION SET WEEK_START = 7;",
    )
}}
SELECT
    DATE_TRUNC('WEEK', DATE(a.created_at_timestamp)) AS date,
    COUNT(DISTINCT actor_id) AS val
FROM {{ ref('fact_crypto_repo_commits') }} a
INNER JOIN {{ ref('fact_ecosystem_repos') }} b
    ON a.ecosystem_id = b.ecosystem_id
    AND a.repo_name = b.ecosystem_repo_name
WHERE
    1=1
    -- Exclude forks
    AND b.is_fork = FALSE
    {% if is_incremental() %}
        and DATE_TRUNC('WEEK', DATE(a.created_at_timestamp)) >= (SELECT MAX(date) FROM {{ this }}) OR
        -- Do a full refresh on Mondays once the mapping is updated
        IFF(DAYOFWEEKISO(current_date()) = 1, TRUE, FALSE)
    {% endif %}
GROUP BY
    1
