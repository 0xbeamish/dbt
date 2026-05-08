{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="NEAR",
    snowflake_warehouse='NEXTGEN_NEAR_LARGE',
    group="near"
) }}

{# Gold layer: view pass-through from Bronze using gold_columns('nearvm','transactions').
   `fee` is already FLOAT NEAR-denominated at Bronze (raw yoctoNEAR kept in
   additional_chain_metadata.fee_yocto). #}

select
    {{ gold_columns('nearvm', 'transactions') }}
from {{ ref("bronze_near_transactions") }}
