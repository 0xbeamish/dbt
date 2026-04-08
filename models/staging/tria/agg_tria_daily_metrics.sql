-- Daily aggregated metrics for Tria card at the (date, chain, token) grain.
-- Metrics: dau (distinct from_address), txns, transfer_volume.
-- Retained for ad-hoc analysis; ez_metrics models query fact directly for correct DAU.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="TRIA",
        incremental_strategy="merge",
        unique_key=["date", "chain", "token"],
    )
}}

select
    date,
    chain,
    token,
    count(distinct from_address) as dau,
    count(*) as txns,
    sum(transfer_volume) as transfer_volume
from {{ ref("fact_tria_transfers") }}
{% if is_incremental() %}
where date >= (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}
group by date, chain, token
