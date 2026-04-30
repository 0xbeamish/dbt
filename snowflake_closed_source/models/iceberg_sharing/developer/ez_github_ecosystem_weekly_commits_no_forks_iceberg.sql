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
FROM DEVELOPER.PROD_CORE.EZ_GITHUB_ECOSYSTEM_WEEKLY_COMMITS_NO_FORKS
WHERE
    1=1
{% if is_incremental() %}
    AND DATE > (SELECT MAX(DATE) FROM {{ this }})
{% endif %}
