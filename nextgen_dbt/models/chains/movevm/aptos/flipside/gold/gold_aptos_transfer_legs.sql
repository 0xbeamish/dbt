{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transfer_legs",
    materialized="incremental",
    unique_key=["block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_APTOS_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_APTOS_MEDIUM', 'NEXTGEN_APTOS_2XL')],
    database="GOLD",
    schema="APTOS"
) }}

{# Gold layer: Aptos transfer LEGS (one row per DepositEvent/WithdrawEvent).
   Read directly from Bronze (Silver disabled). Leg-pair reconstruction into
   one-row-per-transfer happens at core/movevm/fact_movevm_token_transfers
   via the shared build_movevm_leg_pair_reconstruction macro.

   Schema: gold_columns('movevm', 'transfer_legs') — preserves all fields the
   pairing macro needs (transfer_event, account_address, leg_id, amounts,
   token metadata, module_type, etc.). #}

with bronze_legs as (
    select * from {{ ref("bronze_aptos_transfer_legs") }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
)

select
    {{ gold_columns('movevm', 'transfer_legs') }}
from bronze_legs
