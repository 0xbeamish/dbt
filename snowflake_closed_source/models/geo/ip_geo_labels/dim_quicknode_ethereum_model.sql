{{ config(materialized="table", snowflake_warehouse="QUICKNODE") }}
{{ ip_geo_labels("ethereum") }}
