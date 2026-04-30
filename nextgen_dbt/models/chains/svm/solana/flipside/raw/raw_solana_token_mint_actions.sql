{{ config(
    alias="fact_token_mint_actions",
    materialized="view",
    database="RAW",
    schema="SOLANA",
    group="solana",
    snowflake_warehouse='SOLANA'
) }}

{# RAW layer: 1:1 view over Flipside source with type casting only.
   No renaming, no filtering — exact mirror of source schema. #}

select
    block_timestamp::timestamp_ntz(9) as block_timestamp,
    block_id::number(38,0) as block_id,
    tx_id::varchar(16777216) as tx_id,
    index::number(38,0) as index,
    token_account::varchar(16777216) as token_account,
    mint_amount::float as mint_amount,
    mint::varchar(16777216) as mint,
    mint_authority::varchar(16777216) as mint_authority,
    succeeded::boolean as succeeded,
    decimal::number(38,0) as decimal,
    fact_token_mint_actions_id::varchar(32) as fact_token_mint_actions_id,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("SOLANA_FLIPSIDE_DEFI", "fact_token_mint_actions") }}
