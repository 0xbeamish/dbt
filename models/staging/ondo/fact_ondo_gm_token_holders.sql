{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date", "chain", "contract_address", "gm_token_holder"],
        on_schema_change="append_new_columns",
        snowflake_warehouse="ONDO"
    )
}}

-- Holders model — partner-facing. Filters T-% test deployments at this
-- consumer layer (per dim_ondo_token_addresses architecture: dim is honest
-- superset, metrics are curated view).
--
-- Incremental on (date, chain, contract_address, gm_token_holder). Per-chain
-- balance models already overlap 3 days for upstream corrections; we mirror
-- that window here. Holders that drop balance_native to 0 in the new window
-- are absent from the source and therefore not upserted — and the same was
-- true in the prior run, so {{ this }} stays consistent.

SELECT
    ab.date
    , 'ethereum' as chain
    , ab.token
    , ab.contract_address
    , ab.address as gm_token_holder
FROM {{ ref("fact_ondo_ethereum_address_balances") }} ab
WHERE ab.balance_native > 0
  AND UPPER(ab.token) NOT LIKE 'T-%'
{% if is_incremental() %}
  AND ab.date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
{% endif %}

UNION ALL

SELECT
    ab.date
    , 'bsc' as chain
    , ab.token
    , ab.contract_address
    , ab.address as gm_token_holder
FROM {{ ref("fact_ondo_bsc_address_balances") }} ab
WHERE ab.balance_native > 0
  AND UPPER(ab.token) NOT LIKE 'T-%'
{% if is_incremental() %}
  AND ab.date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
{% endif %}

UNION ALL

SELECT
    ab.date
    , 'solana' as chain
    , ab.token
    , ab.contract_address
    , ab.address as gm_token_holder
FROM {{ ref("fact_ondo_solana_address_balances") }} ab
WHERE ab.balance_native > 0
  AND UPPER(ab.token) NOT LIKE 'T-%'
{% if is_incremental() %}
  AND ab.date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
{% endif %}

UNION ALL

SELECT
    ab.date
    , 'hyperevm' as chain
    , ab.token
    , ab.contract_address
    , ab.address as gm_token_holder
FROM {{ ref("fact_ondo_hyperevm_address_balances") }} ab
WHERE ab.balance_native > 0
  AND UPPER(ab.token) NOT LIKE 'T-%'
{% if is_incremental() %}
  AND ab.date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
{% endif %}
