{{ config(materialized="table", snowflake_warehouse="GEO") }} {{ geo_labels() }}
