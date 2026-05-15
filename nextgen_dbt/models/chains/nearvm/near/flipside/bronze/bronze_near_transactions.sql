{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_NEAR_LARGE',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_NEAR_LARGE', 'NEXTGEN_NEAR_2XL')],
    post_hook=["{{ set_clustering_key(['block_date']) }}"],
    full_refresh=var("allow_full_refresh_near_transactions", false),
    database="BRONZE",
    schema="NEAR",
    group="near"
) }}

{# Bronze layer: All NEAR transactions — no filter (needed for fundamentals).
   TX_SIGNER and TX_RECEIVER are NEAR account IDs (named .near / .tg / etc,
   or 64-char implicit hex). Flipside stores lowercase; we record an
   address-format flag in additional_chain_metadata per transaction.

   yoctoNEAR precision: transaction_fee is NUMBER(38,0) yoctoNEAR upstream.
   Bronze exposes `fee` as FLOAT NEAR (/ 1e24) to match nearvm.transactions
   gold_schema. The raw yoctoNEAR NUMBER(38,0) is echoed in
   additional_chain_metadata.fee_yocto so analytical queries needing
   sub-nano-NEAR precision can still pull it. (Matches the SVM pattern of
   Bronze-adjusted FLOAT + raw metadata.) #}

with {{ chain_assignment('near', 'nearvm') }},

raw_txns as (
    select * from {{ ref("raw_near_transactions") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
)

select
    r.block_timestamp,
    r.block_timestamp::date                                          as block_date,
    r.block_id                                                       as block_number,
    r.tx_hash                                                        as transaction_hash,
    r.tx_signer,
    r.tx_receiver,
    (r.transaction_fee / 1e24)::float                                as fee,
    r.gas_used,
    r.attached_gas,
    r.tx_succeeded                                                   as succeeded,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'flipside'                                                       as source_system,
    r.fact_transactions_id                                           as source_unique_id,
    object_construct(
        'nonce',                   r.nonce,
        'signature',               r.signature,
        'fee_yocto',               r.transaction_fee,
        'signer_address_format',   case
                                     when r.tx_signer rlike '^[0-9a-f]{64}$' then 'implicit_hex'
                                     when r.tx_signer is not null then 'named'
                                     else null
                                   end,
        'receiver_address_format', case
                                     when r.tx_receiver rlike '^[0-9a-f]{64}$' then 'implicit_hex'
                                     when r.tx_receiver is not null then 'named'
                                     else null
                                   end
    )::variant                                                       as additional_chain_metadata,
    md5(concat_ws('|',
        coalesce(r.tx_signer, ''),
        coalesce(r.tx_receiver, ''),
        coalesce(r.transaction_fee::varchar, ''),
        coalesce(r.gas_used::varchar, ''),
        coalesce(r.attached_gas::varchar, ''),
        coalesce(r.tx_succeeded::varchar, '')
    ))                                                               as source_row_hash,
    current_timestamp::timestamp_ntz                                 as ingested_at,
    current_timestamp::timestamp_ntz                                 as updated_at
from raw_txns r
cross join chain_assignment c
-- Defensive dedup: NEAR_FLIPSIDE.CORE.FACT_TRANSACTIONS has 12 byte-identical
-- duplicate rows across historical partitions (2020-11 through 2022-01) — same
-- tx_hash repeated with all columns matching including fact_transactions_id.
-- Source-side data quality issue (Flipside double-publish); mirrors the EVM
-- pattern from PR #3824 + Celo PR #3240 + TON PR #4636. tx_hash on NEAR is
-- Base58 — case-preserve.
qualify row_number() over (partition by r.tx_hash order by r.block_timestamp desc) = 1
