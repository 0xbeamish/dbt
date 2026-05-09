{{ config(
    alias="fact_token_transfers",
    materialized="view",
    database="GOLD",
    schema="RIPPLE",
    snowflake_warehouse='NEXTGEN_RIPPLE_LARGE',
    group="ripple"
) }}

{# Gold layer: Simple view pass-through from Bronze (no Silver layer for XRPL).
   Column list enforced by gold_columns macro against gold_schema.sql
   xrpl.token_transfers. Unfiltered — stablecoin scoping is downstream. #}

select
    {{ gold_columns('xrpl', 'token_transfers') }}
from {{ ref("bronze_ripple_token_transfers") }}
