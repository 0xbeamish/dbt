{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_priced_transfers",
    materialized="incremental",
    unique_key="datetime::date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'datetime')],
    snowflake_warehouse='NEXTGEN_RIPPLE_LARGE',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_RIPPLE_LARGE', 'NEXTGEN_RIPPLE_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="RAW",
    schema="RIPPLE",
    group="ripple"
) }}

{# RAW layer: incremental table over Sonarverse XRP share PRICED_TRANSFERS
   with type casting only. No renaming, no decoding, no row-level filtering
   beyond the incremental window.

   Source cardinality as of 2026-04-24: ~1.46B rows, 2013-01-02 onward.

   Materialized to a table (was a view) to mirror the ethereum.flipside.raw
   pattern — see raw_ripple_transactions.sql header for the full motivation.

   KEY PRESERVATION:
     - TRANSFER_INDEX: -999 is a SonarX sentinel meaning "main transfer of the
       transaction" (not a real sequence number). Preserved AS-IS — bronze
       layer includes transfer_index in the composite PK so -999 rows don't
       collapse. Do NOT coerce to NULL or synthesize a zero-based ordinal.
     - SYMBOL: arrives as either 3-char ASCII ticker (XRP, USD, RLUSD, EUR,
       CNY) OR 40-char uppercase hex-encoded string for non-standard tokens
       (e.g. 524C555344000000000000000000000000000000 = RLUSD, padded).
       Bronze decodes hex→ASCII.
     - TOKEN_ADDRESS: NULL/empty for native XRP; IOU issuer r... address
       otherwise.
     - SOURCE_VALUE is raw pre-decimal value (drops for XRP, token units for
       IOU). VALUE is decimal-normalized. USD_VALUE is Sonarverse-priced.

   DATE_CREATED / DATE_UPDATED are Sonarverse load timestamps; excluded from
   any Bronze content hash per feedback_hash_exclude_timestamps. #}

select
    ledger_index::number(38,0)                  as ledger_index,
    timestamp::number(38,0)                     as timestamp,
    datetime::timestamp_ntz(0)                  as datetime,
    ledger_hash::varchar                        as ledger_hash,
    transaction_index::number(38,0)             as transaction_index,
    transaction_hash::varchar                   as transaction_hash,
    transfer_type::varchar                      as transfer_type,
    transfer_index::number(19,0)                as transfer_index,
    from_address::varchar                       as from_address,
    to_address::varchar                         as to_address,
    token_address::varchar                      as token_address,
    symbol::varchar                             as symbol,
    source_value::float                         as source_value,
    value::float                                as value,
    usd_value::float                            as usd_value,
    date_created::timestamp_ntz(9)              as date_created,
    date_updated::timestamp_ntz(9)              as date_updated,
    current_timestamp::timestamp_ntz            as ingested_at,
    current_timestamp::timestamp_ntz            as updated_at
from {{ source("SONARX_XRP", "PRICED_TRANSFERS") }}
where {{ build_date_cte_filter(
    date_column='datetime',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
