-- Daily aggregated metrics for SolCard at the (date, token) grain.
-- Metrics: dau (distinct from_address), txns, transfer_volume.
-- Single chain (solana) so no chain dimension in the grain.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="SOLCARD",
        incremental_strategy="merge",
        unique_key=["date", "token"],
    )
}}

select
    date,
    token,
    count(distinct from_address) as dau,
    count(*) as txns,
    sum(transfer_volume) as transfer_volume
from {{ ref("fact_solcard_transfers") }}
{% if is_incremental() %}
where date >= (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}
group by date, token
