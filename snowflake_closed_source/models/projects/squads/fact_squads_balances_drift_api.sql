-- depends_on: {{ source('PROD_LANDING', 'raw_squads_drift_balances') }}
{{config(
    materialized="table",
    snowflake_warehouse="SQUADS"
)}}

WITH
-- Data pull from the drift api using modal
-- See raw_squads_drift_balances for the lineage and modal call
drift_api_data as (
    select *
    from dlt_landing.raw_drift_earn_snapshots.earn_snapshots
    where market_index = 0
    qualify row_number() over (partition by address, ts, market_index order by load_time desc) = 1
)
select
    to_timestamp(ts)::date as date
    , user_authority
    , balance as balance_native
    , balance * 1e6 as balance_raw
from drift_api_data
left join {{ref('dim_squads_drift_user_mapping')}} on address = user
where date < to_date(sysdate())
