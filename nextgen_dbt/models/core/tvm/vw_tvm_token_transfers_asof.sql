{{ config(
    alias="vw_token_transfers_asof",
    materialized="view",
    database="GOLD",
    schema="TVM",
    snowflake_warehouse='NEXTGEN_TON_LARGE',
    group="tvm_core"
) }}

-- AUDIT/TIME-TRAVEL VIEW: Labeled transfers at any past system time
--
-- Reconstructs what labels were known at a given point in system time.
-- Uses temporal join to dim_address_labels SCD2 dimension.
--
-- Reads from vw_tvm_token_transfers_enriched (universal enriched view) to
-- pick up decimals/pricing (amount_native, amount_usd, price_usd,
-- token_symbol), event classification, protocol contracts, and supply
-- impact flags.
--
-- NOTE: dim_address_labels is not built for TVM yet. Joins are scaffolded
-- but commented out. When enabled, use session variables for time-travel
-- (mirrors the EVM asof view).
--
-- USAGE:
--   -- Default: current labels (equivalent to is_current=true)
--   SELECT * FROM GOLD.TVM.VW_TOKEN_TRANSFERS_ASOF
--   WHERE block_date BETWEEN '2025-01-01' AND '2025-01-31';
--
--   -- "As of" a past system time (what did we know on Jan 15?):
--   SET as_of_ts = '2025-01-15 00:00:00'::timestamp_ntz;
--   SELECT * FROM GOLD.TVM.VW_TOKEN_TRANSFERS_ASOF
--   WHERE block_date BETWEEN '2025-01-01' AND '2025-01-31';

{% set as_of_expr = "coalesce(try_to_timestamp_ntz(getvariable('as_of_ts')), current_timestamp::timestamp_ntz)" %}

select
    tt.*

    {# SCAFFOLDED: Uncomment when dim_address_labels is ready for TVM
    -- FROM ADDRESS LABELS (as of system time)
    , fl.entity_name as from_entity_name
    , fl.entity_category as from_entity_category
    , fl.geography as from_geography
    , fl.is_bot as from_is_bot

    -- TO ADDRESS LABELS (as of system time)
    , tl.entity_name as to_entity_name
    , tl.entity_category as to_entity_category
    , tl.geography as to_geography
    , tl.is_bot as to_is_bot

    , {{ as_of_expr }} as as_of_system_ts
    #}

from {{ ref("vw_tvm_token_transfers_enriched") }} tt

{# SCAFFOLDED: Uncomment when dim_address_labels is ready for TVM.
   TVM addresses are case-preserving (UPPERCASE hex `0:HEX...` today;
   Base64-url eventually). The dim is expected to keep TVM addresses
   case-preserving — DO NOT lower() at the join boundary for TVM
   (unlike the EVM asof view which lowers because EVM dim is lowercase).
   See bronze_protocol_contracts vm_type gating for the same principle.
left join {{ ref("dim_address_labels") }} fl
    on tt.from_address = fl.address
    and tt.artemis_chain_id = fl.artemis_chain_id
    and fl.effective_start_ts <= {{ as_of_expr }}
    and fl.effective_end_ts > {{ as_of_expr }}
left join {{ ref("dim_address_labels") }} tl
    on tt.to_address = tl.address
    and tt.artemis_chain_id = tl.artemis_chain_id
    and tl.effective_start_ts <= {{ as_of_expr }}
    and tl.effective_end_ts > {{ as_of_expr }}
#}
