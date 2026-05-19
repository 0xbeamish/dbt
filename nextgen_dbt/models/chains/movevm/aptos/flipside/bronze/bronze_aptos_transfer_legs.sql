{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transfer_legs",
    materialized="incremental",
    unique_key=["block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    snowflake_warehouse='NEXTGEN_APTOS_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_APTOS_MEDIUM', 'NEXTGEN_APTOS_2XL')],
    database="BRONZE",
    schema="APTOS"
) }}

{# Bronze layer: Normalize Flipside Aptos transfer LEGS (one row per DepositEvent/WithdrawEvent).
   Pairing into one-row-per-transfer happens at core/movevm/fact_movevm_token_transfers
   via build_movevm_leg_pair_reconstruction (shared with Sui via movevm_chains_config).
   - account_address, token_address, store_address lowercased at Bronze (hex)
   - amount stays raw integer; amount_adjusted is amount / pow(10, DIM_TOKENS.DECIMALS)
   - LEFT JOIN DIM_TOKENS for decimals — coalesce(decimals, 0) gives pass-through for unknown tokens
     (surface unknown-decimal tokens in a downstream schema test rather than silently zeroing)
   - Preserve coin-module vs fungible-asset-module signal in additional_chain_metadata:
     creation_number populated → legacy coin module; null → new fungible-asset module
   - Preserve store_address (Move-object holding the fungible balance) for fungible-asset txs
#}

with raw_transfers as (
    select * from {{ ref("raw_aptos_transfers") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
      and account_address is not null
      and token_address is not null
),

dim_tokens as (
    select
        token_address::varchar as token_address,
        decimals::number(38,0) as decimals,
        name::varchar as name,
        symbol::varchar as symbol
    from {{ source("APTOS_FLIPSIDE", "DIM_TOKENS") }}
),

{{ chain_assignment('aptos', 'movevm') }}

select
    rt.block_number::number(38,0) as block_number,
    rt.block_timestamp::timestamp_ntz as block_timestamp,
    rt.block_timestamp::date as block_date,
    rt.tx_hash::varchar as transaction_hash,
    rt.version::number(38,0) as transaction_index,
    rt.event_index::number(38,0) as event_index,
    rt.fact_transfers_id::varchar as leg_id,
    rt.transfer_event::varchar as transfer_event,
    lower(rt.account_address)::varchar as account_address,
    lower(rt.token_address)::varchar as token_address,
    lower(rt.store_address)::varchar as store_address,
    rt.amount::number(38,0) as amount_raw,
    (rt.amount / pow(10, coalesce(dt.decimals, 0)))::float as amount,
    dt.decimals::number(38,0) as token_decimals,
    dt.symbol::varchar as token_symbol,
    dt.name::varchar as token_name,
    rt.is_fungible::boolean as is_fungible,
    rt.success::boolean as tx_succeeded,
    case
        when rt.creation_number is not null then 'coin'
        else 'fungible_asset'
    end::varchar as module_type,
    object_construct(
        'creation_number', rt.creation_number,
        'fact_transfers_id', rt.fact_transfers_id,
        'modified_timestamp', rt.modified_timestamp,
        'token_decimals_resolved', dt.decimals
    )::variant as additional_chain_metadata,
    ca.artemis_chain_id::varchar as artemis_chain_id,
    ca.chain::varchar as chain,
    ca.vm_type::varchar as vm_type,
    'flipside'::varchar as source_system,
    rt.ingested_at::timestamp_ntz as ingested_at,
    md5(
        coalesce(rt.fact_transfers_id, '') || '|' ||
        coalesce(rt.version::varchar, '') || '|' ||
        coalesce(rt.event_index::varchar, '') || '|' ||
        coalesce(rt.transfer_event, '') || '|' ||
        coalesce(rt.account_address, '') || '|' ||
        coalesce(rt.token_address, '') || '|' ||
        coalesce(rt.amount::varchar, '')
    )::varchar as source_row_hash
from raw_transfers rt
left join dim_tokens dt
    on lower(rt.token_address) = lower(dt.token_address)
cross join chain_assignment ca
-- Defense-in-depth final-SELECT guard (mirrors the fact_movevm_address_balances
-- fix in #4682). A leg with NULL account_address or NULL token_address is
-- unrouteable — it has no owner to attribute the balance to and no token it
-- is a leg of — and propagates downstream into NULL-keyed
-- fact_movevm_token_transfers / fact_movevm_address_balances rows. The
-- raw_transfers CTE already filters these for new data (#4661); this guard
-- is redundant for the steady state on purpose: it survives any future
-- refactor that restructures the source CTE, and makes the not_null
-- invariant explicit at the model's output boundary.
--
-- NOT retroactive: this is an incremental (delete+insert, lookback) model.
-- 88 pre-existing NULL legs on 6 historical dates (2025-11-28, 2025-12-01..04,
-- 2026-05-12 — all NULL in the Flipside source itself, is_fungible=TRUE) sit
-- outside every subsequent lookback window and are NOT cleared by a normal
-- run. They require a scoped backfill of those 6 partitions (with this filter
-- in place) to remove.
where rt.account_address is not null
  and rt.token_address is not null
