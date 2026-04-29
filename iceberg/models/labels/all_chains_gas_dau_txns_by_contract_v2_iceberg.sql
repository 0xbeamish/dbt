{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="LABELS",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="all_chains_gas_dau_txns_by_contract_v2",
        partition_by=["chain", "date"],
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'date, namespace, LEFT(contract_address, 3)',
            'partitioned_order_by': 'chain',
            'partitioned_order_by_breakdown': 'discrete'
        }) }}",
        snowflake_warehouse='ICEBERG_SHARING'
    )
}}

SELECT
    * EXCLUDE (date),
    date::DATE AS date
FROM {{ source('prod', 'all_chains_gas_dau_txns_by_contract_v2') }}
