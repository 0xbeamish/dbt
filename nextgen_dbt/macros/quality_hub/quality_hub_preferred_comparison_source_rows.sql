{#
    Canonical Quality Hub source-row adapter.

    This macro is the only adapter layer between metrics cubes / external source
    tables and the canonical long Quality Hub observation table. It intentionally
    avoids materializing per-metric `vw_comparison_*` models; those retired
    surfaces are represented here as inline source CTEs.

    Scope: the initial implementation is Ethereum-only for stablecoin legacy
    parity because the available legacy QH sources are Ethereum-specific. New
    chains should extend this adapter explicitly rather than assuming the current
    CTEs are chain-universal.

    Output grain:
      aggregate keys + legacy_qh_metric + legacy_qh_source + value

    `dim_quality_hub_metric_series` maps legacy metric/source labels into the
    durable taxonomy:
      domain + metric + metric_type + source + series_label + unit
#}

{% macro quality_hub_emit_legacy_source(
    paired_cte,
    grain_type,
    legacy_qh_metric,
    value_column,
    threshold_key,
    emitted_from_model
) %}
    {%- set warn_relative = read_validation_threshold('comparison', 'metrics.' ~ threshold_key, 'warn_relative') -%}
    {%- set absolute_floor = read_validation_threshold('comparison', 'metrics.' ~ threshold_key, 'absolute_floor') -%}
    {%- set direction = read_validation_threshold('comparison', 'metrics.' ~ threshold_key, 'direction') -%}
    {%- set parity_status = read_validation_threshold('comparison', 'metrics.' ~ threshold_key, 'parity_status') -%}

    select
        block_date::date as block_date,
        '{{ grain_type }}'::varchar as grain_type,
        chain::varchar as chain,
        lower(contract_address)::varchar as contract_address,
        cast(null as varchar) as symbol,
        cast(null as varchar) as artemis_protocol_id,
        cast(null as varchar) as labeled_transfer_type,
        '{{ legacy_qh_metric }}'::varchar as legacy_qh_metric,
        'legacy'::varchar as legacy_qh_source,
        {{ value_column }}::float as value,
        {{ warn_relative }}::float as tolerance_relative,
        {{ absolute_floor }}::float as tolerance_absolute,
        '{{ direction }}'::varchar as direction,
        case
            when {{ value_column }} is null then 'unavailable'
            else 'pass'
        end::varchar as source_status,
        '{{ parity_status }}'::varchar as source_parity_status,
        0::float as source_abs_diff_vs_legacy,
        0::float as source_rel_diff_vs_legacy,
        '{{ emitted_from_model }}'::varchar as emitted_from_model
    from {{ paired_cte }}
{% endmacro %}

{% macro quality_hub_emit_compared_source(
    paired_cte,
    grain_type,
    legacy_qh_metric,
    legacy_qh_source,
    value_column,
    legacy_value_column,
    threshold_key,
    emitted_from_model,
    missing_status='parity_missing'
) %}
    {%- set warn_relative = read_validation_threshold('comparison', 'metrics.' ~ threshold_key, 'warn_relative') -%}
    {%- set fail_relative = read_validation_threshold('comparison', 'metrics.' ~ threshold_key, 'fail_relative') -%}
    {%- set absolute_floor = read_validation_threshold('comparison', 'metrics.' ~ threshold_key, 'absolute_floor') -%}
    {%- set direction = read_validation_threshold('comparison', 'metrics.' ~ threshold_key, 'direction') -%}
    {%- set parity_status = read_validation_threshold('comparison', 'metrics.' ~ threshold_key, 'parity_status') -%}

    select
        block_date::date as block_date,
        '{{ grain_type }}'::varchar as grain_type,
        chain::varchar as chain,
        lower(contract_address)::varchar as contract_address,
        cast(null as varchar) as symbol,
        cast(null as varchar) as artemis_protocol_id,
        cast(null as varchar) as labeled_transfer_type,
        '{{ legacy_qh_metric }}'::varchar as legacy_qh_metric,
        '{{ legacy_qh_source }}'::varchar as legacy_qh_source,
        {{ value_column }}::float as value,
        {{ warn_relative }}::float as tolerance_relative,
        {{ absolute_floor }}::float as tolerance_absolute,
        '{{ direction }}'::varchar as direction,
        case
            when {{ legacy_value_column }} is null and {{ value_column }} is null then 'unavailable'
            when {{ legacy_value_column }} is null then 'legacy_missing'
            when {{ value_column }} is null then '{{ missing_status }}'
            when abs({{ value_column }} - {{ legacy_value_column }}) < {{ absolute_floor }} then 'pass'
            when abs({{ value_column }} - {{ legacy_value_column }})
                / nullif(greatest(abs({{ legacy_value_column }}), abs({{ value_column }})), 0)
                >= {{ fail_relative }} then 'fail'
            when abs({{ value_column }} - {{ legacy_value_column }})
                / nullif(greatest(abs({{ legacy_value_column }}), abs({{ value_column }})), 0)
                >= {{ warn_relative }} then 'warn'
            else 'pass'
        end::varchar as source_status,
        '{{ parity_status }}'::varchar as source_parity_status,
        abs({{ value_column }} - {{ legacy_value_column }})::float as source_abs_diff_vs_legacy,
        (
            abs({{ value_column }} - {{ legacy_value_column }})
            / nullif(greatest(abs({{ legacy_value_column }}), abs({{ value_column }})), 0)
        )::float as source_rel_diff_vs_legacy,
        '{{ emitted_from_model }}'::varchar as emitted_from_model
    from {{ paired_cte }}
{% endmacro %}

{% macro quality_hub_emit_external_observation(
    paired_cte,
    grain_type,
    legacy_qh_metric,
    legacy_qh_source,
    value_column,
    threshold_key,
    emitted_from_model
) %}
    {%- set warn_relative = read_validation_threshold('comparison', 'metrics.' ~ threshold_key, 'warn_relative') -%}
    {%- set absolute_floor = read_validation_threshold('comparison', 'metrics.' ~ threshold_key, 'absolute_floor') -%}
    {%- set direction = read_validation_threshold('comparison', 'metrics.' ~ threshold_key, 'direction') -%}
    {%- set parity_status = read_validation_threshold('comparison', 'metrics.' ~ threshold_key, 'parity_status') -%}

    select
        block_date::date as block_date,
        '{{ grain_type }}'::varchar as grain_type,
        chain::varchar as chain,
        lower(contract_address)::varchar as contract_address,
        cast(null as varchar) as symbol,
        cast(null as varchar) as artemis_protocol_id,
        cast(null as varchar) as labeled_transfer_type,
        '{{ legacy_qh_metric }}'::varchar as legacy_qh_metric,
        '{{ legacy_qh_source }}'::varchar as legacy_qh_source,
        {{ value_column }}::float as value,
        {{ warn_relative }}::float as tolerance_relative,
        {{ absolute_floor }}::float as tolerance_absolute,
        '{{ direction }}'::varchar as direction,
        case
            when {{ value_column }} is null then 'unavailable'
            else 'pass'
        end::varchar as source_status,
        '{{ parity_status }}'::varchar as source_parity_status,
        cast(null as float) as source_abs_diff_vs_legacy,
        cast(null as float) as source_rel_diff_vs_legacy,
        '{{ emitted_from_model }}'::varchar as emitted_from_model
    from {{ paired_cte }}
{% endmacro %}

{% macro quality_hub_preferred_comparison_source_rows() %}
    with stablecoin_universe as (
        {{ get_stablecoin_contracts('ethereum') }}
    ),

    legacy_transfer_chain_contract as (
        select
            date::date as block_date,
            'ethereum' as chain,
            lower(contract_address) as contract_address,
            sum(stablecoin_transfer_volume)::float as legacy_transfer_volume_value,
            sum(stablecoin_daily_txns)::float as legacy_transfer_count_value,
            count(distinct from_address)::float as legacy_dau_value
        from {{ source('LEGACY_PROD', 'fact_ethereum_stablecoin_metrics_all') }}
        where date >= dateadd('day', -90, current_date)
          and lower(contract_address) in (select contract_address from stablecoin_universe)
        group by 1, 2, 3
    ),

    nextgen_transfer_chain_contract as (
        select
            block_date,
            chain,
            lower(contract_address) as contract_address,
            transfer_volume_usd_filtered::float as nextgen_transfer_volume_filtered_value,
            transfer_volume_usd_observed::float as nextgen_transfer_volume_observed_value,
            transfer_count_filtered::float as nextgen_transfer_count_filtered_value,
            transfer_count_observed::float as nextgen_transfer_count_observed_value,
            unique_senders_filtered::float as nextgen_dau_filtered_value,
            unique_senders_observed::float as nextgen_dau_observed_value
        from {{ ref('agg_daily_evm_transfer_metrics_chain_contract') }}
        where chain = 'ethereum'
          and block_date >= dateadd('day', -90, current_date)
          and lower(contract_address) in (select contract_address from stablecoin_universe)
    ),

    transfer_paired as (
        select
            coalesce(l.block_date, n.block_date) as block_date,
            coalesce(l.chain, n.chain) as chain,
            coalesce(l.contract_address, n.contract_address) as contract_address,
            l.legacy_transfer_volume_value,
            l.legacy_transfer_count_value,
            l.legacy_dau_value,
            n.nextgen_transfer_volume_filtered_value,
            n.nextgen_transfer_volume_observed_value,
            n.nextgen_transfer_count_filtered_value,
            n.nextgen_transfer_count_observed_value,
            n.nextgen_dau_filtered_value,
            n.nextgen_dau_observed_value
        from legacy_transfer_chain_contract l
        full outer join nextgen_transfer_chain_contract n
            on  l.block_date = n.block_date
            and l.chain = n.chain
            and l.contract_address = n.contract_address
    ),

    legacy_supply_holders as (
        select
            date::date as block_date,
            'ethereum' as chain,
            lower(contract_address) as contract_address,
            sum(stablecoin_supply)::float as legacy_supply_value,
            count(distinct case when stablecoin_supply > 0 then address end)::float as legacy_holders_value
        from {{ source('LEGACY_PROD', 'agg_daily_stablecoin_breakdown_with_labels_silver') }}
        where date >= dateadd('day', -90, current_date)
          and chain = 'ethereum'
          and lower(contract_address) in (select contract_address from stablecoin_universe)
        group by 1, 2, 3
    ),

    nextgen_supply_holders as (
        select
            block_date,
            chain,
            lower(contract_address) as contract_address,
            total_supply_usd::float as nextgen_total_supply_value,
            {{ circulating_residual('supply_usd') }}::float as nextgen_circulating_supply_value,
            total_holders::float as nextgen_total_holders_value,
            {{ circulating_residual('holders') }}::float as nextgen_circulating_holders_value
        from {{ ref('agg_daily_evm_supply_metrics_chain_contract') }}
        where chain = 'ethereum'
          and block_date >= dateadd('day', -90, current_date)
          and lower(contract_address) in (select contract_address from stablecoin_universe)
    ),

    coingecko_supply as (
        select
            cg.price_date as block_date,
            cg.chain,
            lower(cg.contract_address) as contract_address,
            (cg.price_usd * cg.circulating_supply)::float as coingecko_supply_value
        from {{ ref('vw_coingecko_daily_token_observations_by_chain') }} cg
        inner join stablecoin_universe u
            on lower(cg.contract_address) = u.contract_address
        where cg.chain = 'ethereum'
          and cg.price_date >= dateadd('day', -90, current_date)
          and cg.circulating_supply is not null
    ),

    dune_supply as (
        select
            block_date,
            chain,
            lower(contract_address) as contract_address,
            peg_supply_usd::float as dune_supply_value
        from {{ ref('agg_dune_stablecoin_supply') }}
        where block_date >= dateadd('day', -90, current_date)
    ),

    supply_holders_paired as (
        select
            coalesce(l.block_date, n.block_date, c.block_date, d.block_date) as block_date,
            coalesce(l.chain, n.chain, c.chain, d.chain) as chain,
            coalesce(l.contract_address, n.contract_address, c.contract_address, d.contract_address) as contract_address,
            l.legacy_supply_value,
            l.legacy_holders_value,
            n.nextgen_total_supply_value,
            n.nextgen_circulating_supply_value,
            n.nextgen_total_holders_value,
            n.nextgen_circulating_holders_value,
            c.coingecko_supply_value,
            d.dune_supply_value
        from legacy_supply_holders l
        full outer join nextgen_supply_holders n
            on  l.block_date = n.block_date
            and l.chain = n.chain
            and l.contract_address = n.contract_address
        full outer join coingecko_supply c
            on  coalesce(l.block_date, n.block_date) = c.block_date
            and coalesce(l.chain, n.chain) = c.chain
            and coalesce(l.contract_address, n.contract_address) = c.contract_address
        full outer join dune_supply d
            on  coalesce(l.block_date, n.block_date, c.block_date) = d.block_date
            and coalesce(l.chain, n.chain, c.chain) = d.chain
            and coalesce(l.contract_address, n.contract_address, c.contract_address) = d.contract_address
    ),

    legacy_fees as (
        select
            date::date as block_date,
            'ethereum' as chain,
            cast(null as varchar) as contract_address,
            stablecoin_fees::float as legacy_fees_value
        from {{ source('LEGACY_PROD', 'fact_ethereum_stablecoin_fees') }}
        where date >= dateadd('day', -90, current_date)
    ),

    nextgen_fees as (
        select
            block_date,
            chain,
            cast(null as varchar) as contract_address,
            fees_usd::float as nextgen_fees_observed_value
        from {{ ref('agg_daily_evm_fees_metrics_chain_asset_class') }}
        where chain = 'ethereum'
          and token_asset_class = 'stablecoin'
          and block_date >= dateadd('day', -90, current_date)
    ),

    fees_paired as (
        select
            coalesce(l.block_date, n.block_date) as block_date,
            coalesce(l.chain, n.chain) as chain,
            cast(null as varchar) as contract_address,
            l.legacy_fees_value,
            n.nextgen_fees_observed_value
        from legacy_fees l
        full outer join nextgen_fees n
            on  l.block_date = n.block_date
            and l.chain = n.chain
    ),

    defillama_chain_metrics as (
        select
            date::date as block_date,
            'ethereum'::varchar as chain,
            cast(null as varchar) as contract_address,
            tvl::float as defillama_chain_tvl_value,
            dex_volumes::float as defillama_chain_dex_volume_value
        from {{ source('LEGACY_PROD', 'agg_defillama_chain_fees_rev_tvl_dex_vol_gold') }}
        where date >= dateadd('day', -90, current_date)
          and lower(defillama_chain_name) = 'ethereum'
    ),

    protocol_enrichment as (
        select
            chain,
            lower(contract_address) as contract_address,
            token_symbol,
            artemis_protocol_id
        from {{ ref('gold_protocol_contracts') }}
        where is_current = true
    ),

    all_source_rows as (
        {{ quality_hub_emit_legacy_source(
            'transfer_paired',
            'chain_contract',
            'stablecoin_transfer_volume_chain_token',
            'legacy_transfer_volume_value',
            'stablecoin_transfer_volume_chain_token',
            'quality_hub_inline_transfer_chain_contract'
        ) }}
    union all
    {{ quality_hub_emit_compared_source(
        'transfer_paired',
        'chain_contract',
        'stablecoin_transfer_volume_chain_token',
        'nextgen_scrubbed',
        'nextgen_transfer_volume_filtered_value',
        'legacy_transfer_volume_value',
        'stablecoin_transfer_volume_chain_token',
        'quality_hub_inline_transfer_chain_contract'
    ) }}
    union all
    {{ quality_hub_emit_compared_source(
        'transfer_paired',
        'chain_contract',
        'stablecoin_transfer_volume_chain_token',
        'nextgen_raw',
        'nextgen_transfer_volume_observed_value',
        'legacy_transfer_volume_value',
        'stablecoin_transfer_volume_chain_token',
        'quality_hub_inline_transfer_chain_contract'
    ) }}
    union all
    {{ quality_hub_emit_legacy_source(
        'transfer_paired',
        'chain_contract',
        'stablecoin_transfer_count_chain_token',
        'legacy_transfer_count_value',
        'stablecoin_transfer_count_chain_token',
        'quality_hub_inline_transfer_chain_contract'
    ) }}
    union all
    {{ quality_hub_emit_compared_source(
        'transfer_paired',
        'chain_contract',
        'stablecoin_transfer_count_chain_token',
        'nextgen_scrubbed',
        'nextgen_transfer_count_filtered_value',
        'legacy_transfer_count_value',
        'stablecoin_transfer_count_chain_token',
        'quality_hub_inline_transfer_chain_contract'
    ) }}
    union all
    {{ quality_hub_emit_compared_source(
        'transfer_paired',
        'chain_contract',
        'stablecoin_transfer_count_chain_token',
        'nextgen_raw',
        'nextgen_transfer_count_observed_value',
        'legacy_transfer_count_value',
        'stablecoin_transfer_count_chain_token',
        'quality_hub_inline_transfer_chain_contract'
    ) }}
    union all
    {{ quality_hub_emit_legacy_source(
        'transfer_paired',
        'chain_contract',
        'stablecoin_dau_chain_token',
        'legacy_dau_value',
        'stablecoin_dau_chain_token',
        'quality_hub_inline_transfer_chain_contract'
    ) }}
    union all
    {{ quality_hub_emit_compared_source(
        'transfer_paired',
        'chain_contract',
        'stablecoin_dau_chain_token',
        'nextgen_scrubbed',
        'nextgen_dau_filtered_value',
        'legacy_dau_value',
        'stablecoin_dau_chain_token',
        'quality_hub_inline_transfer_chain_contract'
    ) }}
    union all
    {{ quality_hub_emit_compared_source(
        'transfer_paired',
        'chain_contract',
        'stablecoin_dau_chain_token',
        'nextgen_raw',
        'nextgen_dau_observed_value',
        'legacy_dau_value',
        'stablecoin_dau_chain_token',
        'quality_hub_inline_transfer_chain_contract'
    ) }}
    union all
    {{ quality_hub_emit_legacy_source(
        'supply_holders_paired',
        'chain_contract',
        'stablecoin_supply',
        'legacy_supply_value',
        'stablecoin_supply',
        'quality_hub_inline_supply_holders_chain_contract'
    ) }}
    union all
    {{ quality_hub_emit_compared_source(
        'supply_holders_paired',
        'chain_contract',
        'stablecoin_supply',
        'nextgen_scrubbed',
        'nextgen_circulating_supply_value',
        'legacy_supply_value',
        'stablecoin_supply',
        'quality_hub_inline_supply_holders_chain_contract'
    ) }}
    union all
    {{ quality_hub_emit_compared_source(
        'supply_holders_paired',
        'chain_contract',
        'stablecoin_supply',
        'nextgen_raw',
        'nextgen_total_supply_value',
        'legacy_supply_value',
        'stablecoin_supply',
        'quality_hub_inline_supply_holders_chain_contract'
    ) }}
    union all
    {{ quality_hub_emit_compared_source(
        'supply_holders_paired',
        'chain_contract',
        'stablecoin_supply',
        'coingecko',
        'coingecko_supply_value',
        'legacy_supply_value',
        'stablecoin_supply',
        'quality_hub_inline_supply_holders_chain_contract',
        'external_missing'
    ) }}
    union all
    {{ quality_hub_emit_compared_source(
        'supply_holders_paired',
        'chain_contract',
        'stablecoin_supply',
        'dune',
        'dune_supply_value',
        'legacy_supply_value',
        'stablecoin_supply',
        'quality_hub_inline_supply_holders_chain_contract',
        'external_missing'
    ) }}
    union all
    {{ quality_hub_emit_legacy_source(
        'supply_holders_paired',
        'chain_contract',
        'stablecoin_tokenholder_count',
        'legacy_holders_value',
        'stablecoin_tokenholder_count',
        'quality_hub_inline_supply_holders_chain_contract'
    ) }}
    union all
    {{ quality_hub_emit_compared_source(
        'supply_holders_paired',
        'chain_contract',
        'stablecoin_tokenholder_count',
        'nextgen_scrubbed',
        'nextgen_circulating_holders_value',
        'legacy_holders_value',
        'stablecoin_tokenholder_count',
        'quality_hub_inline_supply_holders_chain_contract'
    ) }}
    union all
    {{ quality_hub_emit_compared_source(
        'supply_holders_paired',
        'chain_contract',
        'stablecoin_tokenholder_count',
        'nextgen_raw',
        'nextgen_total_holders_value',
        'legacy_holders_value',
        'stablecoin_tokenholder_count',
        'quality_hub_inline_supply_holders_chain_contract'
    ) }}
    union all
    {{ quality_hub_emit_legacy_source(
        'fees_paired',
        'chain',
        'stablecoin_fees',
        'legacy_fees_value',
        'stablecoin_fees',
        'quality_hub_inline_fees_chain'
    ) }}
    union all
    {{ quality_hub_emit_compared_source(
        'fees_paired',
        'chain',
        'stablecoin_fees',
        'nextgen_raw',
        'nextgen_fees_observed_value',
        'legacy_fees_value',
        'stablecoin_fees',
        'quality_hub_inline_fees_chain'
    ) }}
    union all
    {{ quality_hub_emit_external_observation(
        'defillama_chain_metrics',
        'chain',
        'defillama_chain_tvl',
        'defillama',
        'defillama_chain_tvl_value',
        'defillama_chain_tvl',
        'quality_hub_inline_defillama_chain_metrics'
    ) }}
    union all
    {{ quality_hub_emit_external_observation(
        'defillama_chain_metrics',
        'chain',
        'defillama_chain_dex_volume',
        'defillama',
        'defillama_chain_dex_volume_value',
        'defillama_chain_dex_volume',
        'quality_hub_inline_defillama_chain_metrics'
    ) }}
    )

    select
        sr.* exclude (symbol, artemis_protocol_id),
        coalesce(sr.symbol, pe.token_symbol) as symbol,
        coalesce(sr.artemis_protocol_id, pe.artemis_protocol_id) as artemis_protocol_id
    from all_source_rows sr
    left join protocol_enrichment pe
        on sr.chain = pe.chain
       and lower(sr.contract_address) = pe.contract_address
{% endmacro %}
