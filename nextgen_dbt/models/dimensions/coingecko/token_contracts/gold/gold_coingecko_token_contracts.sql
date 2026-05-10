-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="token_contracts",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    snowflake_warehouse="NEXT_GEN_XL",
    database="GOLD",
    schema="COINGECKO_TOKEN_CONTRACTS",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_coingecko", false),
    contract={"enforced": true}
) }}

{#
    GOLD SCD2 dim — per-chain token contracts (ERC-20-style hex only per F3).

    Contract-enforced (F1) because this is the replacement target for 369 legacy
    `dim_coingecko_token_map` consumers. Schema drift here would silently break
    the `(chain, contract_address)` JOIN across the platform.
#}

select
    artemis_coingecko_contract_id,
    coingecko_token_id,
    chain,
    contract_address,
    token_symbol,
    decimals,
    effective_start_ts,
    effective_end_ts,
    is_current,
    change_ts,
    source_system,
    source_rank,
    ingested_at,
    change_id,
    coingecko_contract_sk,
    attribute_hash
from {{ ref("silver_coingecko_token_contracts") }}
