{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="TRADEXYZ",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="fact_tradexyz_weekly_cohorts",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'cohort_week, week_number'
        }) }}",
        snowflake_warehouse='ICEBERG_SHARING'
    )
}}

{# Iceberg companion for fact_tradexyz_weekly_cohorts.

   Mirrors the existing fact_app_retention_datahub_iceberg pattern:
   reads from the regular Snowflake table that the staging dbt model writes,
   re-materializes as Iceberg with duckdb='true' tag, Modal sync replicates
   the iceberg copy into the DuckDB hot tier within ~1 day. After this lands,
   data-svc's fact_tradexyz_weekly_cohorts queries hit DuckDB instead of
   falling back to Snowflake.

   The cohort_week::TIMESTAMP_NTZ(6) cast matches the polymarket retention
   iceberg precedent (DATE → TIMESTAMP for DuckDB compatibility downstream).
#}

SELECT
    * EXCLUDE (cohort_week),
    cohort_week::TIMESTAMP_NTZ(6) AS cohort_week
FROM pc_dbt_db.prod.fact_tradexyz_weekly_cohorts
