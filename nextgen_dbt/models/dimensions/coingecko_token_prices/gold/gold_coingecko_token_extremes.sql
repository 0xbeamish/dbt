{{ config(
    alias="token_extremes",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    on_schema_change="append_new_columns",
    snowflake_warehouse="NEXT_GEN_XL",
    database="GOLD",
    schema="COINGECKO_TOKEN_CONTRACTS",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_coingecko", false)
) }}

{#
    GOLD SCD2 dim — ATH/ATL ratchet. Not contract-enforced initially. Lives in
    COINGECKO_TOKEN_CONTRACTS schema for the same reason token_profile does.
#}

select
    coingecko_token_id,
    ath_usd,
    ath_observed_at,
    atl_usd,
    atl_observed_at,
    effective_start_ts,
    effective_end_ts,
    is_current,
    change_ts,
    source_system,
    source_rank,
    ingested_at,
    change_id,
    coingecko_extremes_sk,
    attribute_hash
from {{ ref("silver_coingecko_token_extremes") }}
