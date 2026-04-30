{{ config(
    alias="vw_token_transfers_asof",
    materialized="view",
    database="GOLD",
    schema="EVM",
    group="evm_core",
    snowflake_warehouse='NEXTGEN_EVM_LARGE'
) }}

-- AUDIT/TIME-TRAVEL VIEW: Labeled transfers at any past system time
--
-- Reconstructs what labels were known at a given point in system time.
-- Uses temporal join to dim_address_labels SCD2 dimension.
--
-- Reads from vw_evm_token_transfers_enriched (enriched view) to pick up
-- decimals/pricing (amount_native, amount_usd, price_usd, token_symbol),
-- event classification, protocol contracts, and supply impact flags.
--
-- NOTE: dim_address_labels is not fully built yet. Joins are scaffolded but
-- commented out. When enabled, use session variables for time-travel:
--
-- USAGE:
--   -- Default: current labels (equivalent to is_current=true)
--   SELECT * FROM vw_token_transfers_asof WHERE block_date BETWEEN '2025-01-01' AND '2025-01-31';
--
--   -- "As of" a past system time (what did we know on Jan 15?):
--   SET as_of_ts = '2025-01-15 00:00:00'::timestamp_ntz;
--   SELECT * FROM vw_token_transfers_asof WHERE block_date BETWEEN '2025-01-01' AND '2025-01-31';

{% set as_of_expr = "coalesce(try_to_timestamp_ntz(getvariable('as_of_ts')), current_timestamp::timestamp_ntz)" %}

select
    tt.*

    {# SCAFFOLDED: Uncomment when dim_address_labels is ready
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

from {{ ref("vw_evm_token_transfers_enriched") }} tt

{# SCAFFOLDED: Uncomment when dim_address_labels is ready
left join {{ ref("dim_address_labels") }} fl
    on lower(tt.from_address) = fl.address
    and tt.artemis_chain_id = fl.artemis_chain_id
    and fl.effective_start_ts <= {{ as_of_expr }}
    and fl.effective_end_ts > {{ as_of_expr }}
left join {{ ref("dim_address_labels") }} tl
    on lower(tt.to_address) = tl.address
    and tt.artemis_chain_id = tl.artemis_chain_id
    and tl.effective_start_ts <= {{ as_of_expr }}
    and tl.effective_end_ts > {{ as_of_expr }}
#}
