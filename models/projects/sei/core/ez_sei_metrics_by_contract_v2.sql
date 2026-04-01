-- depends_on {{ ref("fact_sei_transactions_v2") }}
{{
    config(
        materialized="incremental",
        unique_key=["contract_address", "date"],
        snowflake_warehouse="SEI_LG",
        incremental_strategy="merge",
        on_schema_change="append_new_columns",
        database="sei",
        schema="core",
        alias="ez_metrics_by_contract_v2",
        tags=["ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var('backfill_date', none) %}

-- Aggregate transaction metrics
-- Using any_value instead of max for string columns (more efficient)
with txn_metrics as (
    select
        contract_address,
        raw_date::date as date,
        any_value(name) as name,
        any_value(chain) as chain,
        any_value(app) as app,
        any_value(friendly_name) as friendly_name,
        any_value(category) as category,
        sum(tx_fee) as gas,
        sum(gas_usd) as gas_usd,
        count(distinct tx_hash) as txns,
        count(distinct coalesce(account_abstraction_sca, from_address)) as dau
    from {{ ref("fact_sei_transactions_v2") }}
    where
        raw_date < to_date(sysdate())
        {% if is_incremental() %}
            {% if backfill_date %}
                and raw_date >= date('{{ backfill_date }}')
            {% else %}
                and raw_date >= (select dateadd('day', -3, max(date)) from {{ this }})
            {% endif %}
        {% endif %}
    group by raw_date::date, contract_address
)

select
    tm.date,
    tm.contract_address,
    tm.chain,
    tm.name,
    tm.app,
    tm.friendly_name,
    tm.category,
    tm.gas,
    tm.gas_usd,
    tm.txns,
    tm.dau,
    null as real_users
from txn_metrics tm
