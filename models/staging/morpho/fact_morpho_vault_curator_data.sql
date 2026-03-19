{{
    config(
        materialized="incremental",
        unique_key=["vault_address", "date"],
        incremental_strategy="merge",
        snowflake_warehouse="MORPHO"
    )
}}

{#
    Final curator data model: joins forward-filled governance fields to AUM timeseries.
    Refs fact_morpho_onchain_aum (daily AUM) and fact_morpho_vault_registry (vault metadata + governance history).
    Produces the same output columns as the original monolithic model to preserve the downstream interface.
#}

{% set governance_fields = [
    {'name': 'fee', 'column': 'fee_rate', 'cast': '::float', 'history_path': 'historicalState:fee'},
    {'name': 'curator', 'column': 'curator_address', 'cast': '::string', 'history_path': 'historicalState:curator'},
    {'name': 'owner', 'column': 'owner_address', 'cast': '::string', 'history_path': 'historicalState:owner'},
    {'name': 'fee_recipient', 'column': 'fee_recipient_address', 'cast': '::string', 'history_path': 'historicalState:feeRecipient'},
] %}

with aum as (
    select * from {{ ref("fact_morpho_onchain_aum") }}
    {% if is_incremental() %}
    where date >= dateadd('day', -3, current_date)
    {% endif %}
)

, vault_registry as (
    select * from {{ ref("fact_morpho_vault_registry") }}
)

-- ============================================================
-- Governance data from API historicalState (forward-filled)
-- ============================================================

{% for field in governance_fields %}
, {{ field.name }}_history as (
    select
        v.vault_address,
        to_timestamp(pt.value:x::int)::date as effective_date,
        pt.value:y{{ field.cast }} as {{ field.column }}
    from vault_registry v,
        lateral flatten(input => v.vault_obj:{{ field.history_path }}) as pt
)

, {{ field.name }}_forward_filled as (
    select
        a.vault_address,
        a.date,
        h.{{ field.column }}
    from aum a
    inner join {{ field.name }}_history h
        on a.vault_address = h.vault_address
        and h.effective_date <= a.date
    qualify row_number() over (
        partition by a.vault_address, a.date
        order by h.effective_date desc
    ) = 1
)
{% endfor %}

-- ============================================================
-- Final output
-- ============================================================

select
    a.date,
    a.vault_address,
    a.vault_name,
    a.vault_symbol,
    a.chain,
    a.chain_id,
    a.asset_symbol,
    a.asset_address,
    a.asset_decimals,
    a.creation_date,
    a.creator_address,
    lower(curator_forward_filled.curator_address) as curator_address,
    lower(owner_forward_filled.owner_address) as owner_address,
    lower(fee_recipient_forward_filled.fee_recipient_address) as fee_recipient_address,
    fee_forward_filled.fee_rate,
    a.total_assets_usd,
    a.current_apy as apy,
    a.current_net_apy as net_apy
from aum a
left join fee_forward_filled
    on a.vault_address = fee_forward_filled.vault_address
    and a.date = fee_forward_filled.date
left join curator_forward_filled
    on a.vault_address = curator_forward_filled.vault_address
    and a.date = curator_forward_filled.date
left join owner_forward_filled
    on a.vault_address = owner_forward_filled.vault_address
    and a.date = owner_forward_filled.date
left join fee_recipient_forward_filled
    on a.vault_address = fee_recipient_forward_filled.vault_address
    and a.date = fee_recipient_forward_filled.date
qualify row_number() over (
    partition by a.vault_address, a.date
    order by a.total_assets_usd desc nulls last
) = 1
