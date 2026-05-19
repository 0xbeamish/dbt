{#
    Refreshes the iceberg metadata for an already-created SF-side
    iceberg table at PC_DBT_DB.PROD.<iceberg_table_name>. The sproc
    re-reads the latest snapshot pointer from the iceberg metadata in
    gs://artemis-biglake-us/ so SF queries see the freshest BQ-produced
    data.

    Mirrors the root project's `refresh_iceberg_table_execute` macro but
    hardcodes PC_DBT_DB.PROD for the same reasons as the sibling macros
    (nextgen_dbt models materialize at GOLD.STELLAR, which would resolve
    {{ this.database }}.{{ this.schema }} wrong).

    Pairs with refresh_iceberg_table + create_iceberg_table as the
    3-call pre-hook trio. Order matters: refresh stage → create table →
    refresh metadata.

    Usage:
        pre_hook=["{{ refresh_iceberg_table_execute('gold_stellar_token_transfers_iceberg') }}"]
#}

{% macro refresh_iceberg_table_execute(iceberg_table_name) %}
    CALL PC_DBT_DB.PROD.refresh_iceberg_table_sp('{{ iceberg_table_name }}', 'PC_DBT_DB', 'PROD')
{% endmacro %}
