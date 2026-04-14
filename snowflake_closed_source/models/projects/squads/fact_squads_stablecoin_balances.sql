{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key="unique_id",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        snowflake_warehouse="SQUADS",
    )
}}

{% set backfill_date = var("backfill_date", None) %}
-- Be very careful backfilling this table. It is used for reporting with the sqauds/coinbase partnership. 
-- Please communicate any changes with squads teams. 
{% set backfill_contract_address = var("backfill_contract_address", None) %}
select 
    date
    , address
    , squad_address
    , vault_address
    , program_id
    , product
    , contract_address
    , symbol
    , stablecoin_supply_native
    , stablecoin_supply
    , chain
    , unique_id
from {{source("PROD", "fact_solana_stablecoin_balances")}}
inner join {{ref("dim_squad_token_accounts")}} squads 
    on lower(squads.token_account) = lower(address)
{% if backfill_contract_address %}
    where lower(contract_address) = lower('{{ backfill_contract_address }}')
{% elif is_incremental() %}
    {% if backfill_date %}
        where date >= DATE('{{ backfill_date }}')
    {% else %}
        where date > (select max(this.date) from {{ this }} as this)
    {% endif %}
{% endif %}