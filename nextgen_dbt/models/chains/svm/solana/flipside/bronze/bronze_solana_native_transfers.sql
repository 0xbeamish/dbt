{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_native_transfers",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_SOLANA_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_SOLANA_XL', 'NEXTGEN_SOLANA_2XL')],
    post_hook=["{{ set_clustering_key(['block_date']) }}"],
    full_refresh=var("allow_full_refresh_solana_native_transfers", false),
    database="BRONZE",
    schema="SOLANA",
    group="solana"
) }}

{# Bronze layer: Native SOL transfers from System Program (fact_events).
   WSOL (wrapped SOL) is an SPL token, not a native transfer — it belongs
   in token_transfers, not here.

   SCOPE: Only System Program 'transfer' instructions. Excludes:
   - createAccount / createAccountWithSeed (lamports are rent deposits, not value transfers)
   - transferWithSeed (rare, can add if needed)
   - Self-transfers (source = destination) — a no-op for System Program lamport moves
   This captures intentional SOL movement between accounts.

   SELF-TRANSFER DECISION: Excluded here because a System Program transfer
   from an account to itself is definitionally a no-op (zero net movement).
   This matches EVM native_transfers (transactions CTE). Note: token_transfers
   does NOT exclude self-transfers — matches legacy fact_solana_token_transfers
   and EVM fact_evm_token_transfers, where self-transfers can have semantic
   meaning (e.g., token approvals, internal accounting). Downstream p2p/filtered
   models apply their own self-transfer exclusions.

   Extracted from fact_events instruction JSON:
     instruction:parsed:info:source → from_address
     instruction:parsed:info:destination → to_address
     instruction:parsed:info:lamports → amount in lamports (/ 1e9 for SOL)

   High-volume table; sizing set to XL incremental / 2XL full refresh.
   For current row-count baselines across the chain fleet, see
   nextgen_dbt/documentation/overview/CHAIN_FACT_TABLE_DIRECTORY.md
   (literal counts intentionally excluded from this comment to avoid
   staleness). #}

{# PRICING NOTE: No amount_usd/price_usd at Bronze. EVM fact_evm_native_transfers
   materializes pricing via daily_token_prices_by_id. To add SOL pricing, create
   vw_svm_native_transfers_enriched joining to daily_token_prices_by_id
   WHERE coingecko_id = 'solana'. #}

{# GAS FEES NOTE: EVM fact_evm_native_transfers includes gas fees as
   native_transfer_source='gas_fee'. SVM does not — transaction fees are in
   bronze_solana_transactions.fee. Add a gas_fees CTE from transactions
   if gas fee rows are needed in native_transfers. #}

with chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'solana'
        and is_current = true
),

native_transfers as (
    select
        block_timestamp,
        block_timestamp::date as block_date,
        block_id as block_number,
        tx_id as transaction_hash,
        index as event_index,
        instruction:parsed:info:source::varchar as from_address,
        instruction:parsed:info:destination::varchar as to_address,
        (instruction:parsed:info:lamports::number / 1e9)::float as amount,
        fact_events_id as source_unique_id
    from {{ ref("raw_solana_events") }}
    where program_id = '11111111111111111111111111111111'
        and instruction:parsed:type::varchar = 'transfer'
        and succeeded = true
        and instruction:parsed:info:source::varchar is not null
        and instruction:parsed:info:destination::varchar is not null
        and instruction:parsed:info:source::varchar != instruction:parsed:info:destination::varchar
        and {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
)

select
    r.block_timestamp,
    r.block_date,
    r.block_number,
    r.transaction_hash,
    r.event_index,
    r.from_address,
    r.to_address,
    r.amount,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'flipside' as source_system,
    r.source_unique_id,
    object_construct()::variant as additional_chain_metadata,
    md5(concat_ws('|',
        coalesce(r.from_address, ''),
        coalesce(r.to_address, ''),
        coalesce(r.amount::varchar, '')
    )) as source_row_hash,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from native_transfers r
cross join chain_assignment c
