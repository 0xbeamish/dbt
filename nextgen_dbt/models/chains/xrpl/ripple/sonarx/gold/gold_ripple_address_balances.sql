{{ config(
    alias="fact_address_balances",
    materialized="view",
    database="GOLD",
    schema="RIPPLE",
    snowflake_warehouse='NEXTGEN_RIPPLE_LARGE',
    group="ripple"
) }}

{# Gold layer: Simple view pass-through from Bronze (no Silver layer for XRPL).
   Column list enforced by gold_columns macro against gold_schema.sql
   xrpl.address_balances. Unfiltered — stablecoin scoping is downstream. #}

select
    {{ gold_columns('xrpl', 'address_balances') }}
from {{ ref("bronze_ripple_address_balances") }}
