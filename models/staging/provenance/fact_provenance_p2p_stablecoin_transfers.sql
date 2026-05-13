{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "index"],
        snowflake_warehouse=var('provenance_warehouse', 'NEXTGEN_PROVENANCE_MEDIUM'),
        incremental_predicates=["DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -5, sysdate())"]
    )
}}

-- Peer-to-peer YLDS transfers in USD. Filters fact_provenance_stablecoin_transfers
-- to transfers where BOTH sender and recipient are end-user EOA addresses
-- (per dim_provenance_eoa_addresses), then prices each row in USD via the
-- waterfall_stablecoin_prices macro.
--
-- Inlined instead of calling the shared p2p_stablecoin_transfers macro
-- because that macro's EOA-chain branch hardcodes
-- `pc_dbt_db.prod.fact_<chain>_stablecoin_contracts` instead of using
-- a dbt ref. Works for chains already deployed to prod (solana, near,
-- ton, ripple, hyperevm); breaks during dev iteration on a brand-new
-- chain where the prod table doesn't exist yet. Reproducing the macro's
-- output shape directly avoids the dev/prod resolution mismatch.

{% set backfill_days = 3 %}
{% set new_stablecoin_address = var('contract_address', "") %}

with
    stablecoin_transfers as (
        select * from {{ ref("fact_provenance_stablecoin_transfers") }}
    )

    , distinct_peer_address as (
        select address
        from {{ ref('dim_provenance_eoa_addresses') }}
    )

    , stablecoin_transfers_with_prices as (
        select
            t1.block_timestamp
            , t1.block_number
            , t1.tx_hash
            , t1.index
            , t1.contract_address as token_address
            , t1.from_address
            , t1.to_address
            , t1.amount
            , coalesce(p.shifted_token_price_usd, 1) * t1.transfer_volume as amount_usd
        from stablecoin_transfers t1
        inner join {{ ref('fact_provenance_stablecoin_contracts') }} c
            on lower(t1.contract_address) = lower(c.contract_address)
        left join {{ ref('fact_coingecko_token_date_adjusted_gold') }} p
            on lower(c.coingecko_id) = lower(p.coingecko_id)
            and t1.date = p.date::date
        inner join distinct_peer_address t2 on lower(t1.to_address) = lower(t2.address)
        inner join distinct_peer_address t3 on lower(t1.from_address) = lower(t3.address)
        {% if is_incremental() and new_stablecoin_address == '' %}
            where block_timestamp >= (
                select dateadd('day', -{{ backfill_days }}, max(block_timestamp))
                from {{ this }}
            )
        {% endif %}
        {% if new_stablecoin_address != '' %}
            {% if is_incremental() %}
                and
            {% else %}
                where
            {% endif %}
            lower(t1.contract_address) = lower('{{ new_stablecoin_address }}')
        {% endif %}
    )

    -- Provenance has no labeled cex / market_maker addresses yet in
    -- dim_all_addresses_labeled_gold, so the cex_filter exclusion (which
    -- filters out same-counterparty cex<->cex / mm<->mm txs in the standard
    -- macro) is a no-op for now. Leaving the structural placeholder so the
    -- query mirrors the macro's shape -- once labels arrive, this CTE
    -- starts excluding the right rows.
    , cex_contracts as (
        select address, artemis_application_id as app, artemis_sub_category_id as sub_category
        from {{ ref('dim_all_addresses_labeled_gold') }}
        where chain = 'provenance' and lower(artemis_sub_category_id) in ('cex', 'market_maker')
    )

    , cex_filter as (
        select distinct tx_hash
        from stablecoin_transfers_with_prices
        left join cex_contracts t1 on lower(from_address) = lower(t1.address)
        left join cex_contracts t2 on lower(to_address) = lower(t2.address)
        where t1.app = t2.app
            and lower(t1.sub_category) in ('cex', 'market_maker')
    )

select
    t1.block_timestamp
    , t1.block_number
    , t1.tx_hash
    , t1.index
    , t1.token_address
    , t1.from_address
    , t1.to_address
    , t1.amount
    , t1.amount_usd
from stablecoin_transfers_with_prices t1
where from_address != to_address
    and from_address is not null and to_address is not null
    and lower(to_address)   not in ('marker_void')
    and lower(from_address) not in ('marker_void')
    and lower(tx_hash) not in (select lower(tx_hash) from cex_filter)
{% if is_incremental() and new_stablecoin_address == '' %}
    and block_timestamp >= (
        select dateadd('day', -{{ backfill_days }}, max(block_timestamp))
        from {{ this }}
    )
{% endif %}
{% if new_stablecoin_address != '' %}
    and lower(token_address) = lower('{{ new_stablecoin_address }}')
{% endif %}
qualify row_number() over (partition by tx_hash, index order by block_timestamp desc) = 1
