{#
    Refreshes the SF iceberg stage that federates BQ-produced iceberg
    tables under gs://artemis-biglake-us/. Mirrors the root project's
    `refresh_iceberg_table` macro but with the stage FQN hardcoded to
    PC_DBT_DB.PROD (nextgen_dbt models materialize at GOLD.STELLAR, so
    {{ this.database }}.{{ this.schema }} would resolve wrong).

    Pairs with create_iceberg_table + refresh_iceberg_table_execute as
    the 3-call pre-hook trio used by every nextgen_dbt model that reads
    a BQ-produced iceberg table directly.

    Usage:
        pre_hook=["{{ refresh_iceberg_table('gold_stellar_token_transfers_iceberg') }}"]
#}

{% macro refresh_iceberg_table(iceberg_table_name) %}
    ALTER STAGE PC_DBT_DB.PROD.artemis_bigquery_us_iceberg_stage REFRESH
{% endmacro %}
