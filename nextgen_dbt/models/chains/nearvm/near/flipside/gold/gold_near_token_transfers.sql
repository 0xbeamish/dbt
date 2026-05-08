{{ config(
    alias="fact_token_transfers",
    materialized="view",
    database="GOLD",
    schema="NEAR",
    snowflake_warehouse='NEXTGEN_NEAR_LARGE',
    group="near"
) }}

{# Gold layer: view pass-through from Bronze using
   gold_columns('nearvm','token_transfers'). Not stablecoin-scoped —
   all NEP-141 + native-wrapped transfers pass through. Stablecoin filtering
   happens downstream in a labeled view (future cap ticket). #}

select
    {{ gold_columns('nearvm', 'token_transfers') }}
from {{ ref("bronze_near_token_transfers") }}
