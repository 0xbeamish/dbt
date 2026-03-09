{{ config(materialized="table", snowflake_warehouse="STABLECOIN_APY_SMALL") }}

with latest_stableconin_lending as (
  select
    id
    , extraction_timestamp
  from {{ ref("fact_drift_lending_apy") }}
  qualify row_number() over (partition by id order by extraction_timestamp desc) = 1
),

latest_stablecoin_iv as (
  select
    id
    , extraction_timestamp
  from {{ ref("fact_drift_insurance_vault_apy") }}
  qualify row_number() over (partition by id order by extraction_timestamp desc) = 1
)

select
  l.extraction_timestamp as timestamp
  , l.id as id
  , concat(l.id, ' Main Pool') as name
  , l.apy
  , l.borrow_apy
  , l.tvl
  , l.symbol
  , l.protocol
  , l.type
  , l.chain
  , l.link
  , a.tvl_score
  , a.daily_avg_apy_l7d
from {{ ref("fact_drift_lending_apy") }} l
join latest_stableconin_lending ll
  on l.id = ll.id
  and l.extraction_timestamp = ll.extraction_timestamp
join {{ ref("agg_drift_stablecoin_apy") }} a
  on l.id = a.id
  and l.type = a.type
union all
select
  i.extraction_timestamp as timestamp
  , i.id as id
  , concat(i.id, ' Insurance Vault') as name
  , i.apy
  , null as borrow_apy
  , i.tvl
  , i.symbol
  , i.protocol
  , i.type
  , i.chain
  , i.link
  , a.tvl_score
  , a.daily_avg_apy_l7d
from {{ ref("fact_drift_insurance_vault_apy") }} i
join latest_stablecoin_iv li
  on i.id = li.id
  and i.extraction_timestamp = li.extraction_timestamp
join {{ ref("agg_drift_stablecoin_apy") }} a
  on i.id = a.id
  and i.type = a.type