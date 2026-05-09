{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_address_balances",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    post_hook=["{{ set_clustering_key(['contract_address', 'block_date']) }}"],
    full_refresh=var("allow_full_refresh_ripple_address_balances", false),
    snowflake_warehouse='NEXTGEN_RIPPLE_LARGE',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_RIPPLE_LARGE', 'NEXTGEN_RIPPLE_XL')],
    database="BRONZE",
    schema="RIPPLE",
    group="ripple"
) }}

{# Bronze layer: end-of-day XRPL trust-line + native-XRP balances + per-day
   flow decomposition from SONARX_XRP_BALANCES.XRP_SHARE_BALANCES.TOKEN_BALANCES.

   GRAIN: one row per (address, contract_address, symbol, block_date) where
   the balance changed that day. Matches the SVM sparse-balance contract.
   Consumers resolve "balance on date D" via max(block_date) <= D.

   KEY TRANSFORMS:
     - End-of-day snapshot: last row of the day (ordered by block_timestamp
       then transaction_index) carries the authoritative balance.
     - Flow decomposition: credits/debits derived from `difference`
       (balance - previous_balance) — Sonarverse pre-computes this so we
       don't re-derive.
     - daily_net_flow_native = SUM(difference) per day per (address, mint).
     - Symbol: prefer SYMBOL_DECODED from source; fall back to raw SYMBOL if
       decoded is NULL. Same hex-ASCII logic as bronze_ripple_token_transfers
       — here Sonarverse already supplies it, so no decode macro needed.

   ADDRESS CASE NOTE: base58, case-sensitive. Preserve original case on
   address and contract_address.

   NOTE on downstream scoping: Gold is unfiltered (matches fact_xrpl schema);
   stablecoin-only aggregation happens at labeled-view / metrics layer. #}

with chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'ripple'
      and is_current = true
),

source_rows as (
    select
        r.datetime                              as block_timestamp,
        r.datetime::date                        as block_date,
        r.ledger_index,
        r.transaction_index,
        r.account_address                       as address,
        r.token_address                         as contract_address,
        coalesce(r.symbol_decoded, r.symbol)    as symbol,
        r.previous_balance,
        r.balance,
        r.difference,
        r.usd_balance
    from {{ ref('raw_ripple_token_balances') }} r
    where r.difference is distinct from 0
      and {{ build_date_cte_filter(date_column='r.datetime', lookback_days=lookback_days) }}
),

{# Flow aggregation per (day, address, contract, symbol). Sonarverse ships
   `difference = balance - previous_balance` — we sum it to get net flow and
   split into positive/negative buckets for credits/debits. #}
daily_flows as (
    select
        block_date,
        address,
        contract_address,
        symbol,
        sum(case when difference > 0 then difference else 0 end)    as daily_credits_native,
        sum(case when difference < 0 then difference else 0 end)    as daily_debits_native,
        sum(difference)                                             as daily_net_flow_native
    from source_rows
    group by 1, 2, 3, 4
),

{# End-of-day snapshot: last row of the day carries authoritative state. #}
end_of_day as (
    select
        block_date,
        address,
        contract_address,
        symbol,
        balance,
        previous_balance,
        usd_balance
    from source_rows
    qualify row_number() over (
        partition by block_date, address, contract_address, symbol
        order by block_timestamp desc, ledger_index desc, transaction_index desc
    ) = 1
)

select
    b.block_date,
    b.address,
    b.contract_address,
    b.symbol,
    b.balance,
    b.previous_balance,
    f.daily_net_flow_native,
    b.usd_balance,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'sonarx' as source_system,
    md5(concat_ws('|',
        coalesce(b.address, ''),
        coalesce(b.contract_address, ''),
        coalesce(b.symbol, ''),
        coalesce(b.block_date::varchar, '')
    )) as source_unique_id,
    object_construct_keep_null(
        'daily_credits_native', f.daily_credits_native,
        'daily_debits_native',  f.daily_debits_native
    )::variant as additional_chain_metadata,
    md5(concat_ws('|',
        coalesce(b.balance::varchar, ''),
        coalesce(b.previous_balance::varchar, ''),
        coalesce(f.daily_net_flow_native::varchar, ''),
        coalesce(b.usd_balance::varchar, '')
    )) as source_row_hash,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from end_of_day b
inner join daily_flows f
    on b.block_date       = f.block_date
   and b.address          = f.address
   and b.contract_address is not distinct from f.contract_address
   and b.symbol           = f.symbol
cross join chain_assignment c
