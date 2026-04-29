-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="token_profile",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    snowflake_warehouse="NEXT_GEN_XL",
    database="GOLD",
    schema="COINGECKO_TOKEN_CONTRACTS",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_coingecko", false)
) }}

{#
    GOLD SCD2 dim — rare-change token attributes. Not contract-enforced initially
    (F4 decision table: "append_new_columns" until >10 downstream consumers). Lives
    in COINGECKO_TOKEN_CONTRACTS schema alongside the contracts dim per Bolton's
    §1b schema grouping.
#}

select
    coingecko_token_id,
    token_name,
    token_symbol,
    image_url,
    max_supply,
    effective_start_ts,
    effective_end_ts,
    is_current,
    change_ts,
    source_system,
    source_rank,
    ingested_at,
    change_id,
    coingecko_token_sk,
    attribute_hash
from {{ ref("silver_coingecko_token_profile") }}
