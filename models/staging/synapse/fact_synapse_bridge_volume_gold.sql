{{ config(materialized="table", snowflake_warehouse='SYNAPSE') }}

select date, bridge_volume, fees, inflow, outflow, app, chain, category
from {{ ref("fact_synapse_bridge_volume") }}
