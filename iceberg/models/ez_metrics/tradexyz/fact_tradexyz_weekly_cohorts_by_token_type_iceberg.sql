{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="TRADEXYZ",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="fact_tradexyz_weekly_cohorts_by_token_type",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'cohort_week, token_type, week_number'
        }) }}",
        snowflake_warehouse='ICEBERG_SHARING'
    )
}}

{# Iceberg companion for fact_tradexyz_weekly_cohorts_by_token_type.
   Mirrors the ez_hip3_metrics_by_token_type_iceberg pattern: re-materialize
   the staging fact as Iceberg with duckdb='true' so Modal sync replicates
   it into the DuckDB hot tier. After this lands, data-svc's
   /perps/tradexyz-retention/?token_type=… queries hit DuckDB instead of
   falling back to Snowflake.

   Source path is hardcoded as `pc_dbt_db.prod.fact_tradexyz_weekly_cohorts_by_token_type`
   (bare schema reference, no {{ ref() }} or {{ source() }}) because dbt
   ref-graph doesn't span the iceberg sub-project to the root project.
   This is the established cross-project pattern — see
   fact_app_retention_datahub_iceberg.sql for precedent. #}

SELECT
    * EXCLUDE (cohort_week),
    cohort_week::TIMESTAMP_NTZ(6) AS cohort_week
FROM pc_dbt_db.prod.fact_tradexyz_weekly_cohorts_by_token_type
