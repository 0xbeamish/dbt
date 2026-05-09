{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_token_transfers",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    post_hook=["{{ set_clustering_key(['contract_address', 'block_date']) }}"],
    full_refresh=var("allow_full_refresh_ripple_token_transfers", false),
    snowflake_warehouse='NEXTGEN_RIPPLE_LARGE',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_RIPPLE_LARGE', 'NEXTGEN_RIPPLE_XL')],
    database="BRONZE",
    schema="RIPPLE",
    group="ripple"
) }}

{# Bronze layer: all XRPL value movements from PRICED_TRANSFERS — native XRP
   payments + IOU transfers. Unfiltered (stablecoin scoping is downstream —
   labeled view / metrics mart), mirroring the SVM universal-transfers pattern
   but at Bronze rather than a separate fact.

   KEY TRANSFORMS:
     1. TRANSFER_INDEX = -999 preserved as-is. Composite unique grain is
        (block_date, transaction_hash, transfer_index, transfer_type,
         from_address, to_address, contract_address, symbol) — the _all/
        schema.yml test enforces this. Do NOT coerce -999 to NULL.
     2. SYMBOL hex→ASCII decode: when the input is a 40-char uppercase hex
        blob, decode via HEX_DECODE_STRING(...) and rtrim NULs; otherwise
        pass through. We derive `symbol` (decoded) and also keep the raw
        original inside additional_chain_metadata for audit.
     3. is_native_xrp flag: symbol='XRP' AND token_address IS NULL — the
        authoritative XRPL native marker. IOU transfers have a non-null
        issuer.
     4. Amount: pass through Sonarverse's `VALUE` (already decimal-normalized
        for both XRP and IOU). `source_value` retained for audit. For native
        XRP: VALUE = SOURCE_VALUE / 10^6 (drops→XRP). For IOU: VALUE =
        SOURCE_VALUE (Sonarverse pre-flattens the mantissa+exponent encoding).
     5. `amount_usd` = USD_VALUE (Sonarverse-priced). May be NULL for tokens
        without a price feed (e.g. BBRL placeholder-bbrl). Preserved, not
        filtered.

   ADDRESS CASE NOTE: XRPL addresses are base58 (case-sensitive by design).
   Preserve original case on from_address, to_address, contract_address.
   Downstream joins to address-label dims (gold_protocol_contracts) match
   case-for-case — xrpl is in the case-preserve set in
   bronze_protocol_contracts.sql, so do NOT lower() either side at the join. #}

with chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'ripple'
      and is_current = true
),

raw_transfers as (
    select *
    from {{ ref("raw_ripple_priced_transfers") }}
    where {{ build_date_cte_filter(date_column='datetime', lookback_days=lookback_days) }}
),

{# Hex→ASCII decode for non-standard XRPL currency codes (40-char uppercase hex).
   Examples:
     '524C555344000000000000000000000000000000' → 'RLUSD'
     '586F676500000000000000000000000000000000' → 'Xoge'
   XRPL encodes symbols >3 chars as hex-padded to 160 bits (40 hex chars);
   actual UTF-8 bytes are left-aligned, zero-padded on the right.

   Matching rule: exactly 40 characters, all uppercase hex [0-9A-F].
   Anything else (3-char ASCII ticker, lowercase, shorter length) passes
   through unchanged.

   NB: many XRPL tokens use non-standard hex codes whose bytes are NOT valid
   UTF-8 (e.g. '03DF681D83EA91BB712F21FF2FBBC89954161F30' — an XLS-15
   interest-bearing currency code). try_hex_decode_string returns NULL on
   invalid UTF-8; we fall back to the raw hex so we never crash the model
   and downstream consumers can still join on the original code. #}
decoded as (
    select
        r.*,
        case
            when r.symbol rlike '^[0-9A-F]{40}$'
                then coalesce(
                    rtrim(try_hex_decode_string(r.symbol), chr(0)),
                    r.symbol
                )
            else r.symbol
        end                                                     as decoded_symbol,
        (lower(r.symbol) = 'xrp' and r.token_address is null)   as is_native_xrp
    from raw_transfers r
)

select
    d.datetime                              as block_timestamp,
    d.datetime::date                        as block_date,
    d.ledger_index                          as block_number,
    d.transaction_hash                      as transaction_hash,
    d.transaction_index                     as transaction_index,
    d.transfer_index                        as transfer_index,
    d.transfer_type                         as transfer_type,
    d.from_address                          as from_address,
    d.to_address                            as to_address,
    d.token_address                         as contract_address,
    d.decoded_symbol                        as symbol,
    d.value                                 as amount,
    d.source_value                          as source_value,
    d.usd_value                             as amount_usd,
    d.is_native_xrp                         as is_native_xrp,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'sonarx' as source_system,
    md5(concat_ws('|',
        coalesce(d.transaction_hash, ''),
        coalesce(d.transfer_index::varchar, ''),
        coalesce(d.transfer_type, ''),
        coalesce(d.from_address, ''),
        coalesce(d.to_address, ''),
        coalesce(d.token_address, ''),
        coalesce(d.symbol, '')
    ))                                      as source_unique_id,
    object_construct_keep_null(
        'ledger_hash',         d.ledger_hash,
        'timestamp_unix',      d.timestamp,
        'raw_symbol',          d.symbol,
        'source_value_native', d.source_value
    )::variant                              as additional_chain_metadata,
    md5(concat_ws('|',
        coalesce(d.transaction_hash, ''),
        coalesce(d.transfer_index::varchar, ''),
        coalesce(d.transfer_type, ''),
        coalesce(d.from_address, ''),
        coalesce(d.to_address, ''),
        coalesce(d.token_address, ''),
        coalesce(d.decoded_symbol, ''),
        coalesce(d.value::varchar, ''),
        coalesce(d.source_value::varchar, ''),
        coalesce(d.usd_value::varchar, '')
    )) as source_row_hash,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from decoded d
cross join chain_assignment c
