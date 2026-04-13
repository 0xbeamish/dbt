{{ config(materialized="table") }}
select
    block_date,
    source_chain,
    destination_chain,
    'Not Categorized' as category,
    'ibc' as app,
    sum(amount_usd) as amount_usd
from {{ ref("injective_ibc_flows") }}
where destination_chain != 'wormhole'
group by 1, 2, 3

union all

select
    block_date,
    source_chain,
    destination_chain,
    'Not Categorized' as category,
    'peggy' as app,
    sum(amount_usd) as amount_usd
from {{ ref("injective_peggy_flows") }}
group by 1, 2, 3

union all

select
    date as block_date,
    source_chain,
    destination_chain,
    'Not Categorized' as category,
    'wormhole' as app,
    sum(amount_usd) as amount_usd
from {{ source("INJECTIVE", "injective_flows") }}
group by 1, 2, 3
