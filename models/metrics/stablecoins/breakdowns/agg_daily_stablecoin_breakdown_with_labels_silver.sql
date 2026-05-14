-- depends_on: {{ ref('fact_arbitrum_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_avalanche_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_base_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_bsc_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_celo_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_ethereum_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_mantle_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_optimism_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_polygon_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_solana_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_sui_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_ton_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_tron_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_sonic_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_kaia_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_aptos_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_ripple_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_stellar_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_sei_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_hyperevm_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_katana_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_linea_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_plasma_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_near_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_monad_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_tempo_stablecoin_contracts') }}
-- depends_on: {{ ref('fact_provenance_stablecoin_contracts') }}

{{ config(
    materialized="incremental"
    , unique_key="unique_id"
    , snowflake_warehouse="STABLECOIN_V2_LG"
) }}

{% set chain_list = ['arbitrum', 'avalanche', 'base', 'bsc', 'celo', 'ethereum', 'mantle', 'optimism', 'polygon', 'solana', 'sui', 'ton', 'tron', 'sonic', 'kaia', 'aptos', 'ripple', 'stellar', 'sei', 'hyperevm', 'katana', 'linea', 'plasma', 'near', 'monad', 'tempo', 'provenance'] %}
{% set list_stablecoin_address = var('list_stablecoin_address', []) %}
{% set backfill_chain = var("backfill_chain", None) %}

with
    daily_data as (
    {% if is_incremental() and list_stablecoin_address | length > 0 %}
        -- If specific addresses exist, check if they exist in fact_<chain>_stablecoin_contracts before querying
        {% for chain in chain_list %}
            select *
            from {{ ref("ez_" ~ chain ~ "_stablecoin_metrics_by_address_with_labels") }}
            where lower (contract_address) IN (
                    select lower(contract_address)
                    from {{ ref("fact_" ~ chain ~ "_stablecoin_contracts") }}
                    where lower(contract_address) IN (
                        {% for address in list_stablecoin_address %}
                            lower('{{ address }}'){% if not loop.last %}, {% endif %}
                        {% endfor %}
                    )
                )
            {% if not loop.last %} union all {% endif %}
        {% endfor %}
    {% elif backfill_chain %}
        select *
        from {{ ref("ez_" ~ backfill_chain ~ "_stablecoin_metrics_by_address_with_labels") }}
    {% else %}
        {% for chain in chain_list %}
            select *
            from {{ ref("ez_" ~ chain ~ "_stablecoin_metrics_by_address_with_labels") }}
            {% if is_incremental() %}
                where date >= (select DATEADD('day', -3, max(date)) from {{ this }})
            {% endif %}
            {% if not loop.last %} union all {% endif %}
        {% endfor %}
    {% endif %}
)

select
    date,
    address,
    name,
    friendly_name,
    icon,
    artemis_application_id,
    INITCAP(REPLACE(artemis_application_id, '_', ' ')) as application,
    artemis_category_id,

    is_wallet,

    contract_address,
    symbol,

    stablecoin_transfer_volume,
    stablecoin_daily_txns,
    artemis_stablecoin_transfer_volume,
    artemis_stablecoin_daily_txns,
    p2p_stablecoin_transfer_volume,
    p2p_stablecoin_daily_txns,
    stablecoin_supply,
    chain,
    unique_id
from daily_data
where date < to_date(sysdate())
