{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="coingecko_token_contracts",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    snowflake_warehouse="NEXT_GEN_XL",
    database="SILVER",
    schema="COINGECKO_TOKEN_CONTRACTS",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_coingecko", false)
) }}

{#
    SCD2 silver for CoinGecko per-chain TOKEN CONTRACTS.

    Per F3 (final plan): ERC-20-style hex contracts only. NO native pseudo-addresses
    in this dim (no ':native' or ':gas' synthetic strings — Bolton addendum §Q4
    was overridden by Chris). Native coins are NOT represented here; they live in
    `gold_coingecko_daily_token_observations` and are joined via
    `gold_chains_metadata.gas_token_coingecko_id` when chain-level enrichment is
    needed.

    Sources: existing `bronze_chain_contract_addresses_coingecko` (CG API) and
    `bronze_chain_contract_addresses_seed` (curated). The Silver `map` model deduped
    on lower(chain, address) + priority; we replicate that here but emit SCD2 rows
    keyed on (coingecko_token_id, chain, contract_address) so change history is
    retained.

    Mutable attributes: token_symbol, decimals. Immutable composite SK:
    artemis_coingecko_contract_id = surrogate_key(coingecko_token_id, chain, contract_address).

    Multi-cg-id-per-(chain, contract_address) is INTENTIONAL. CG keeps
    multiple `coingecko_token_id` values pointing at the same on-chain
    contract for legitimate reasons — token rebrands where CG retained the
    legacy id, bridged/OFT variants sharing an address, and CG-side metadata
    bugs. Each cg id occupies its own SCD2 partition here; this silver
    preserves all of them as an audit trail.

    The `(chain, contract_address)` JOIN-key invariant downstream consumers
    expect is NOT enforced at this silver — it is enforced at
    `vw_coingecko_token_contracts_canonical` via a 3-rule precedence
    (`gold_protocol_contracts` cross-ref → override seed non-NULL canonical
    pick → override seed NULL=exclusion). The view's
    `unique_canonical_chain_contract_address` test fails loud
    (severity=error) when no rule resolves a collision; engineers reconcile
    by adding a row to `coingecko_canonical_overrides_seed.csv`. See the
    seed's `description` in the gold `schema.yml` for the override workflow.
#}

-- Native-pseudo-address filter (per F3 docstring above + Chris ratify msg 2817a):
-- this dim is hex-contract-only. CG emits synthetic '<chain>:native' / '<chain>:gas'
-- strings for native coins (ETH, BNB, SOL, ...); they must be excluded here so the
-- dim's hex-only contract holds. Native coins route via
-- gold_chains_metadata.gas_token_coingecko_id, not this dim. Detective test
-- `assert_coingecko_token_contracts_no_native_pseudo_addresses` (severity=error)
-- fails loud if any pseudo-address leaks past this filter.
with union_sources as (
    select
        coingecko_token_id,
        chain,
        contract_address,
        symbol,
        decimals,
        ingested_at as observed_at,
        source_system,
        priority as source_rank
    from {{ ref("bronze_chain_contract_addresses_coingecko") }}
    where coingecko_token_id is not null
      and chain is not null
      and contract_address is not null
      and contract_address <> ''
      and lower(contract_address) not like '%:native'
      and lower(contract_address) not like '%:gas'

    union all

    select
        coingecko_token_id,
        chain,
        contract_address,
        symbol,
        decimals,
        ingested_at as observed_at,
        source_system,
        priority as source_rank
    from {{ ref("bronze_chain_contract_addresses_seed") }}
    where coingecko_token_id is not null
      and chain is not null
      and contract_address is not null
      and contract_address <> ''
      and lower(contract_address) not like '%:native'
      and lower(contract_address) not like '%:gas'
),

bronze_source as (
    select
        coingecko_token_id,
        chain,
        contract_address,
        observed_at as change_ts,
        symbol as token_symbol,
        decimals,
        source_system,
        source_rank,
        observed_at
    from union_sources
    {% if is_incremental() %}
        {#
            Lookback window (not a high-watermark) — late-arriving bronze rows
            must be re-observable within the window. The hash-based
            actual_changes filter below keeps re-reads of already-processed rows
            from creating duplicate SCD2 versions.
        #}
        where observed_at >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
    {% endif %}
    qualify row_number() over (
        partition by coingecko_token_id, chain, contract_address
        order by source_rank, observed_at desc nulls last
    ) = 1
),

existing_rows as (
    {% if is_incremental() %}
        select
            coingecko_token_id,
            chain,
            contract_address,
            effective_start_ts as change_ts,
            token_symbol,
            decimals,
            source_system,
            source_rank,
            ingested_at as observed_at,
            change_id,
            attribute_hash
        from {{ this }}
    {% else %}
        select
            null::varchar       as coingecko_token_id,
            null::varchar       as chain,
            null::varchar       as contract_address,
            null::timestamp_ntz as change_ts,
            null::varchar       as token_symbol,
            null::number        as decimals,
            null::varchar       as source_system,
            null::number        as source_rank,
            null::timestamp_ntz as observed_at,
            null::varchar       as change_id,
            null::varchar       as attribute_hash
        where false
    {% endif %}
),

new_rows_with_hash as (
    select
        md5(concat_ws('|',
            coalesce(token_symbol, ''),
            coalesce(decimals::varchar, '')
        )) as attribute_hash,
        {#
            change_id includes source_rank for determinism. Even though the
            `bronze_source` QUALIFY already keeps only one row per
            (coingecko_token_id, chain, contract_address) per run — lowest
            source_rank wins — adding source_rank here makes the surrogate
            resilient to a hypothetical future source whose winner flips
            between runs. The attribute_hash / actual_changes filter still
            prevents the MERGE from opening a new SCD2 version when the
            mutable attributes didn't actually change.
        #}
        {{ dbt_utils.generate_surrogate_key([
            "coingecko_token_id",
            "chain",
            "contract_address",
            "change_ts",
            "source_system",
            "source_rank"
        ]) }} as change_id,
        coingecko_token_id, chain, contract_address, change_ts,
        token_symbol, decimals, source_system, source_rank, observed_at
    from bronze_source
),

all_rows as (
    select
        coingecko_token_id, chain, contract_address, change_ts,
        token_symbol, decimals, source_system, source_rank, observed_at,
        change_id, attribute_hash
    from existing_rows
    union all
    select
        coingecko_token_id, chain, contract_address, change_ts,
        token_symbol, decimals, source_system, source_rank, observed_at,
        change_id, attribute_hash
    from new_rows_with_hash
),

change_detection as (
    select
        *,
        lag(attribute_hash) over (
            partition by coingecko_token_id, chain, contract_address
            order by change_ts asc, source_rank asc, attribute_hash asc
        ) as previous_hash
    from all_rows
),

actual_changes as (
    select *
    from change_detection
    where previous_hash is null or attribute_hash <> previous_hash
),

scd_windowing as (
    select
        *,
        lead(change_ts) over (
            partition by coingecko_token_id, chain, contract_address
            order by change_ts asc, source_rank asc, attribute_hash asc
        ) as next_change_ts
    from actual_changes
)

select
    {{ dbt_utils.generate_surrogate_key([
        "coingecko_token_id",
        "chain",
        "contract_address"
    ]) }} as artemis_coingecko_contract_id,
    coingecko_token_id,
    chain,
    contract_address,
    token_symbol,
    decimals,
    change_ts as effective_start_ts,
    coalesce(
        next_change_ts - interval '0.001 seconds',
        to_timestamp_ntz('9999-12-31')
    ) as effective_end_ts,
    next_change_ts is null as is_current,
    change_ts,
    source_system,
    source_rank,
    observed_at as ingested_at,
    change_id,
    {{ dbt_utils.generate_surrogate_key([
        "coingecko_token_id",
        "chain",
        "contract_address",
        "change_ts",
        "attribute_hash"
    ]) }} as coingecko_contract_sk,
    attribute_hash
from scd_windowing
