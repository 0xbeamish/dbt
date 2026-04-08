-- Daily aggregated metrics for Solayer card at the (date, token) grain.
-- Metrics: dau (distinct from_address), txns, transfer_volume.
-- Single chain (solana) so no chain dimension in the grain.
-- Retained for ad-hoc analysis; ez_metrics models query fact directly for correct DAU.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="SOLAYER",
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
from {{ ref("fact_solayer_transfers") }}
{% if is_incremental() %}
where date >= (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}
group by date, token
