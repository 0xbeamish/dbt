{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="RIPPLE",
    snowflake_warehouse='NEXTGEN_RIPPLE_LARGE',
    group="ripple"
) }}

{# Gold layer: Simple view pass-through from Bronze (no Silver layer for XRPL,
   matches SVM 3-layer template). Column list enforced by gold_columns
   macro against gold_schema.sql xrpl.transactions. #}

select
    {{ gold_columns('xrpl', 'transactions') }}
from {{ ref("bronze_ripple_transactions") }}
