{{
    config(
        materialized="incremental",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="DEVELOPER",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="EZ_GITHUB_ECOSYSTEM_WEEKLY_COMMITS_NO_FORKS",
        snowflake_warehouse='developer'
    )
}}

SELECT
    *
FROM RESULTS.EZ_METRICS.ez_github_ecosystem_weekly_commits_no_forks
WHERE
    1=1
{% if is_incremental() %}
    AND DATE > (SELECT MAX(DATE) FROM {{ this }})
{% endif %}
