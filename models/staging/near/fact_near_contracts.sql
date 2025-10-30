{{ config(materialized="view") }}
select
    date_trunc('week', ez_actions.block_timestamp) as date,
    count(*) contracts_deployed,
    count(distinct(ez_actions.tx_signer)) contract_deployers,
    'near' as chain
from {{ source('NEAR_FLIPSIDE', 'ez_actions') }} ez_actions
join
    {{ source('NEAR_FLIPSIDE', 'fact_transactions') }} fact_transactions
    on ez_actions.tx_hash
    = fact_transactions.tx_hash
where action_name = 'DeployContract'
group by 1
