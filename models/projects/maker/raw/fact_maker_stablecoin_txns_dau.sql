{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="fact_maker_txns_dau"
    )
}}

with dai_metrics as (
    {{ get_stablecoin_metrics("DAI", breakdown='symbol') }}
)
, usds_metrics as (
    {{ get_stablecoin_metrics("USDS", breakdown='symbol') }}
)
select
    date,
    sum(stablecoin_txns) as stablecoin_txns,
    sum(stablecoin_dau) as stablecoin_dau
from dai_metrics
left join usds_metrics using (date)
group by 1
