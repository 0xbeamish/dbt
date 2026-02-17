{{
    config(
        materialized="incremental",
        unique_key=["contract_address", "user_address"],
        snowflake_warehouse="SEI_LG",
        incremental_strategy="merge",
        enabled=false,
    )
}}

{% set backfill_date = var('backfill_date', none) %}

-- Track which users are "real" (>= 2 txns and > 0.0001 gas_usd total)
with user_stats as (
    select
        contract_address,
        coalesce(account_abstraction_sca, from_address) as user_address,
        count(*) as txn_count,
        sum(gas_usd) as total_gas_usd
    from {{ ref("fact_sei_transactions_v2") }}
    where raw_date < to_date(sysdate())
    {% if is_incremental() %}
        {% if backfill_date %}
            and raw_date >= date('{{ backfill_date }}')
        {% else %}
            and raw_date >= (select dateadd('day', -3, max(last_updated)) from {{ this }})
        {% endif %}
    {% endif %}
    group by contract_address, user_address
)

{% if is_incremental() %}
-- Incremental: merge new stats with existing
select
    coalesce(n.contract_address, e.contract_address) as contract_address,
    coalesce(n.user_address, e.user_address) as user_address,
    coalesce(e.txn_count, 0) + coalesce(n.txn_count, 0) as txn_count,
    coalesce(e.total_gas_usd, 0) + coalesce(n.total_gas_usd, 0) as total_gas_usd,
    case
        when (coalesce(e.txn_count, 0) + coalesce(n.txn_count, 0)) >= 2
            and (coalesce(e.total_gas_usd, 0) + coalesce(n.total_gas_usd, 0)) > 0.0001
        then true
        else false
    end as is_real_user,
    sysdate() as last_updated
from user_stats n
full outer join {{ this }} e
    on n.contract_address = e.contract_address
    and n.user_address = e.user_address

{% else %}
-- Initial build
select
    contract_address,
    user_address,
    txn_count,
    total_gas_usd,
    case
        when txn_count >= 2 and total_gas_usd > 0.0001
        then true
        else false
    end as is_real_user,
    sysdate() as last_updated
from user_stats

{% endif %}
