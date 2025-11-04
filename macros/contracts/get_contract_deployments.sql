{% macro get_contract_deployments(chain) %}
select
    '{{chain}}' as chain,
    date_trunc(week, block_timestamp) as date,
    count(distinct from_address) as contract_deployers,
    count(*) as contracts_deployed
{% if chain == 'sei' %}
from {{ source('SEI_FLIPSIDE_CORE_EVM', 'fact_traces') }}
{% elif chain == 'arbitrum' %}
from {{ source('ARBITRUM_FLIPSIDE', 'fact_traces') }}
{% elif chain == 'base' %}
from {{ source('BASE_FLIPSIDE', 'fact_traces') }}
{% elif chain == 'ethereum' %}
from {{ source('ETHEREUM_FLIPSIDE', 'fact_traces') }}
{% elif chain == 'optimism' %}
from {{ source('OPTIMISM_FLIPSIDE', 'fact_traces') }}
{% endif %}
where type in ('CREATE', 'CREATE2')
and trace_succeeded
{% if is_incremental() %}
    and block_timestamp >= (select max(date) from {{ this }})
{% endif %}
group by date
order by date desc
{% endmacro %}
