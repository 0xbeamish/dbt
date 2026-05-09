{{ config(
    alias="fact_address_balances",
    materialized="view",
    database="GOLD",
    schema="XRPL",
    tags=["xrpl_facts"],
    snowflake_warehouse='NEXTGEN_RIPPLE_LARGE',
    group="xrpl_all"
) }}

{# Unified XRPL address balances. UNION ALL generated from xrpl_chains_config()
   via build_xrpl_union_all_sql — one leg per chain whose enabled_facts
   includes 'address_balances'. Single-chain today (Ripple).

   Grain: one row per (account, token, block_date) at end-of-day. Sourced from
   SONARX_XRP_BALANCES.XRP_SHARE_BALANCES.TOKEN_BALANCES which is per-tx trust-line
   balance change per ledger node — bronze layer reduces to end-of-day via
   last-row-per-day window. Unfiltered — stablecoin scoping applied downstream. #}

{{ build_xrpl_union_all_sql('address_balances') }}
