{#
    Creates (idempotent) the SF iceberg table that federates a
    BQ-produced iceberg dataset at PC_DBT_DB.PROD.<iceberg_table_name>.
    The sproc reads the iceberg metadata from gs://artemis-biglake-us/
    via the existing iceberg stage and registers the SF-side table.

    Mirrors the root project's `create_iceberg_table` macro but hardcodes
    PC_DBT_DB.PROD for the sproc location AND the target schema
    (nextgen_dbt models materialize at GOLD.STELLAR, so the root macro's
    {{ this.database }}.{{ this.schema }} substitution would call the
    wrong sproc and target the wrong schema).

    Pairs with refresh_iceberg_table + refresh_iceberg_table_execute as
    the 3-call pre-hook trio.

    Usage:
        pre_hook=["{{ create_iceberg_table('gold_stellar_token_transfers_iceberg') }}"]
#}

{% macro create_iceberg_table(iceberg_table_name) %}
    CALL PC_DBT_DB.PROD.create_iceberg_table_sp('{{ iceberg_table_name }}', 'PC_DBT_DB', 'PROD')
{% endmacro %}
