{{ config(
    alias='vw_token_transfers_asof',
    materialized='view',
    database='GOLD',
    schema='STELLAR',
    snowflake_warehouse='NEXTGEN_STELLAR_LARGE',
    group='stellar_core'
) }}

{# GOLD.STELLAR: Audit / time-travel labeled-transfers view.

   Mirrors vw_evm_token_transfers_asof: reconstructs what address labels
   were known at a given point in system time. Reads from the general
   enriched view; SCD2 dim_address_labels temporal join is scaffolded
   but inactive until the nextgen address-labels dim is built (same
   status as EVM today).

   Usage when active:
       -- Current labels (default)
       SELECT * FROM vw_token_transfers_asof WHERE block_date BETWEEN '2025-01-01' AND '2025-01-31';

       -- "As of" a past system time
       SET as_of_ts = '2025-01-15 00:00:00'::timestamp_ntz;
       SELECT * FROM vw_token_transfers_asof WHERE block_date BETWEEN '2025-01-01' AND '2025-01-31';

   Address case: Stellar Base32 case-sensitive. When the scaffold is
   activated, label joins use direct equality — NO lower(). Differs
   from EVM which lower()s addresses at the join boundary. #}

{% set as_of_expr = "coalesce(try_to_timestamp_ntz(getvariable('as_of_ts')), current_timestamp::timestamp_ntz)" %}

select
    tt.*

    {# SCAFFOLDED: Uncomment when nextgen dim_address_labels is built for Stellar.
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

from {{ ref('vw_stellar_token_transfers_enriched') }} tt

{# SCAFFOLDED: Uncomment when nextgen dim_address_labels is built for Stellar.
   Note: NO lower() — Stellar Base32 case-sensitive.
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
