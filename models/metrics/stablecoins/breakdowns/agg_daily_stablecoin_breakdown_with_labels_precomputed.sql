{{
    config(
        materialized='table',
        snowflake_warehouse='STABLECOIN_V2_LG'
    )
}}
select
    *
from {{ ref('agg_daily_stablecoin_breakdown_with_labels_precomputed_silver') }}
WHERE row_num = 1 and (round(stablecoin_supply, 1) > 0 or round(stablecoin_transfer_volume, 1) > 0 or round(stablecoin_daily_transfers, 1) > 0 or round(stablecoin_dau, 1) > 0)
order by parent, value
