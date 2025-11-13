{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="STABLECOINS",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="agg_daily_stablecoin_breakdown_with_labels_precomputed",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'parent, value',
        }) }}"
    )
}}

select
    * EXCLUDE(path),
    to_json(path) AS path
from PC_DBT_DB.PROD.agg_daily_stablecoin_breakdown_with_labels_precomputed
WHERE row_num = 1 and (round(stablecoin_supply, 1) > 0 or round(stablecoin_transfer_volume, 1) > 0 or round(stablecoin_daily_transfers, 1) > 0 or round(stablecoin_dau, 1) > 0)
order by parent, value
