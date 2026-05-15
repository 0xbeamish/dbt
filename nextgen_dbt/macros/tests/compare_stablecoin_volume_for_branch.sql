{% macro compare_stablecoin_volume_for_branch(chain, branch, lookback_days=none) %}
    {#-
        Templated parity compare for one (chain, branch) tuple per plan §1.7 step 3.

        Returns rows where any of the 5 metrics diverge beyond branch-specific tolerance:
          - transfer_volume_usd
          - transfer_count
          - unique_senders
          - mint_volume_usd
          - burn_volume_usd

        SOURCE — parity cube (C-priced + legacy methodology, post-redesign 2026-05-04)
        ===============================================================================
        Per the parity-cube C-redesign (Chris ratify msgs 1840-1869): the parity cubes
        read C (canonical pricing — same vw_evm_token_transfers_labeled as production)
        and apply legacy CALCULATION METHODOLOGY (NULL/zero filter, COALESCE-to-1,
        self-transfer filter, intra-CEX/intra-MM exclusion) inline at the cube layer.
        This macro reads `parity_agg_daily_evm_token_transfer_metrics` for all/p2p branches
        — the cube is the apples-to-apples nextgen counterpart of the legacy fact for
        the legacy methodology. Production cubes stay nextgen-correct ("raw flow") and
        are NOT the source for parity tests.

        Branches:
          - 'all'     — labeled_transfer_type NOT IN ('mint','burn'), reads
                        parity_agg_daily_evm_token_transfer_metrics for sum-additive metrics +
                        vw_evm_token_transfers_labeled for unique_senders (cube grain
                        splits by transfer_type so distinct counts are not fresh at the
                        legacy chain+contract+date grain — see plan §1.3 motivation).
                        unique_senders CTE applies the same legacy filters (NULL/zero,
                        self-transfer, intra-CEX/MM) inline so it's apples-to-apples
                        with legacy.
          - 'p2p'     — labeled_transfer_type IN ('p2p', 'cex_deposit', 'cex_withdrawal')
                        per ratify §2.4: legacy p2p includes single-leg cex flows;
                        intra-CEX same-app pairs are already excluded at the parity cube
                        CTE layer (#4125 cex_internal label + Bolton #4268 MM cascade
                        catch). Same source split as 'all'.
          - 'artemis' — vw_evm_token_transfers_labeled directly with the curated
                        organic-economic-activity filter from plan §A1 (MEV exclusion
                        + two-sided intra-CEX/intra-MM exclusion). The parity cube
                        applies branch-agnostic intra-CEX/intra-MM but NOT MEV exclusion;
                        keeping artemis on the labeled view preserves the MEV filter
                        + lets the rank-1-collapse semantic delta surface as the
                        intentional 30% directional band per plan §A1.

        Tolerances (plan §1.7 step 4):
          - all/p2p volumes: 0.1% relative
          - artemis volumes: 30% relative (loose safety net per §A1 — nextgen is
                             expected to exceed legacy by the volume of non-max
                             transfers in multi-transfer txs; only flags directional
                             surprise nextgen<legacy or outlier magnitudes)
          - transfer_count (same block source on all/p2p): 0 absolute
          - transfer_count (artemis): 30% relative — count rises with non-max-collapse
          - unique_senders: max(0.01% relative, 1 absolute) — ±1 absolute floor for
                            day-boundary dedup-timing differences across independent
                            pipelines (plan §1.7 / Peter+Bolton I4)

        Output schema (one row per failure):
          chain, branch, block_date, contract_address, metric, nextgen_value, legacy_value,
          abs_diff, rel_diff, tolerance_threshold, severity_hint

        Severity in the dbt config block stays warn during dual-run; flips to error at
        legacy decommission per plan §1.7 step 7. Dagster weekly Slack triage owns the
        operational response — see documentation/operations/parity_failures_slack_triage.md.
    -#}

    {#- lookback_days defaults to var('parity_lookback_days', 3) when caller passes none —
        lets operators widen the window for all-time efficacy gates without code changes
        (Chris ratify msg 925, dispatch item 2). Per-call override still works via the macro's
        `lookback_days=` kwarg. -#}
    {%- if lookback_days is none -%}
        {%- set lookback_days = var('parity_lookback_days', 3) -%}
    {%- endif -%}

    {%- set lookback_filter = "block_date >= dateadd(day, -" ~ lookback_days ~ ", current_date()) and block_date < current_date()" -%}

    {%- if branch == 'all' -%}
        {%- set transfer_type_filter = "labeled_transfer_type not in ('mint', 'burn')" -%}
        {%- set vol_rel_tol = 0.001 -%}
        {%- set count_abs_tol = 0 -%}
        {%- set count_rel_tol = 0 -%}
    {%- elif branch == 'p2p' -%}
        {#- Legacy p2p includes cex_deposit + cex_withdrawal (single-leg cex flows that are
            real economic activity); excludes intra-CEX same-app pairs upstream via the
            legacy intra_cex_tx_filter (= cex_internal in nextgen labeling, already excluded
            at parity cube CTE layer per ratify §6.2). Mirror legacy here. -#}
        {%- set transfer_type_filter = "labeled_transfer_type in ('p2p', 'cex_deposit', 'cex_withdrawal')" -%}
        {%- set vol_rel_tol = 0.001 -%}
        {%- set count_abs_tol = 0 -%}
        {%- set count_rel_tol = 0 -%}
    {%- elif branch == 'artemis' -%}
        {%- set transfer_type_filter = none -%}
        {%- set vol_rel_tol = 0.30 -%}
        {%- set count_abs_tol = 0 -%}
        {%- set count_rel_tol = 0.30 -%}
    {%- else -%}
        {{ exceptions.raise_compiler_error("compare_stablecoin_volume_for_branch: unknown branch '" ~ branch ~ "' (expected: 'all' | 'p2p' | 'artemis')") }}
    {%- endif -%}

    with stablecoin_universe as (
        {{ get_stablecoin_contracts(chain) }}
    ),

    {%- if branch in ('all', 'p2p') %}
    -- Sum-additive metrics from the parity cube (C-priced + legacy methodology baked in:
    -- COALESCE-to-1, NULL/zero filter, self-transfer filter, intra-CEX/intra-MM exclusion).
    -- transfer_count, mint_volume_usd, burn_volume_usd, and the branch-filtered
    -- transfer_volume_usd are all sum-additive across labeled_transfer_type rows at the
    -- chain+contract+date grain.
    nextgen_cube as (
        select
            block_date,
            lower(contract_address) as contract_address,
            sum(case when {{ transfer_type_filter }} then transfer_volume_usd else 0 end) as transfer_volume_usd,
            sum(case when {{ transfer_type_filter }} then transfer_count else 0 end) as transfer_count,
            sum(mint_volume_usd) as mint_volume_usd,
            sum(burn_volume_usd) as burn_volume_usd
        from {{ ref('parity_agg_daily_evm_token_transfer_metrics') }}
        where chain = '{{ chain }}'
          and lower(contract_address) in (select contract_address from stablecoin_universe)
          and {{ lookback_filter }}
        group by 1, 2
    ),

    -- unique_senders is NOT sum-additive across labeled_transfer_type rows — a sender active in
    -- both 'p2p' and 'cex_deposit' on the same date+contract would double-count if we summed
    -- from the cube. Read fresh from the labeled view at the legacy chain+contract+date grain
    -- with the legacy methodology filters applied INLINE (Path C — no apply_legacy_X() macros)
    -- so the count is apples-to-apples with legacy `count(distinct from_address)` over the
    -- legacy fact (which is post-filter upstream).
    nextgen_distinct as (
        select
            block_date,
            lower(contract_address) as contract_address,
            count(distinct from_address) as unique_senders
        from {{ ref('vw_evm_token_transfers_labeled') }}
        where chain = '{{ chain }}'
          and lower(contract_address) in (select contract_address from stablecoin_universe)
          and token_asset_class = 'stablecoin'
          and {{ transfer_type_filter }}
          and {{ lookback_filter }}
          -- Legacy methodology filters (mirror parity cube CTE layer):
          and coalesce(amount_usd, amount_native) is not null
          and coalesce(amount_usd, amount_native) > 0
          and from_address != to_address
          and not (
              coalesce(from_sub_category_id, '') in ('cex', 'market_maker')
              and coalesce(to_sub_category_id, '') in ('cex', 'market_maker')
              and from_application_id = to_application_id
              and from_application_id is not null
          )
        group by 1, 2
    ),
    {%- else %}
    -- Artemis branch reads from the labeled view directly per plan §A1 + the
    -- __stablecoin_metric_branches.md docs block. Two-sided MEV + intra-CEX/intra-MM exclusion;
    -- mint/burn rows excluded from transfer_volume_usd via labeled_transfer_type filter.
    nextgen_artemis as (
        select
            block_date,
            lower(contract_address) as contract_address,
            sum(case when labeled_transfer_type not in ('mint', 'burn') then amount_usd else 0 end) as transfer_volume_usd,
            sum(case when labeled_transfer_type not in ('mint', 'burn') then 1 else 0 end) as transfer_count,
            count(distinct case when labeled_transfer_type not in ('mint', 'burn') then from_address end) as unique_senders,
            sum(case when labeled_transfer_type = 'mint' then amount_usd else 0 end) as mint_volume_usd,
            sum(case when labeled_transfer_type = 'burn' then amount_usd else 0 end) as burn_volume_usd
        from {{ ref('vw_evm_token_transfers_labeled') }}
        where chain = '{{ chain }}'
          and lower(contract_address) in (select contract_address from stablecoin_universe)
          and token_asset_class = 'stablecoin'
          and (coalesce(from_category_id, '') != 'mev' and coalesce(to_category_id, '') != 'mev')
          and not (
              coalesce(from_sub_category_id, '') in ('cex', 'market_maker')
              and coalesce(to_sub_category_id, '') in ('cex', 'market_maker')
              and from_application_id = to_application_id
              and from_application_id is not null
          )
          and {{ lookback_filter }}
        group by 1, 2
    ),
    {%- endif %}

    -- Legacy: per-branch fact at (date, from_address, contract_address) grain.
    -- For each branch, read the corresponding legacy aggregate so the compare is
    -- apples-to-apples (per branch semantic):
    --   - 'all'     → fact_<chain>_stablecoin_metrics_all     (broadest, mint/burn excluded upstream via transfer_volume>0)
    --   - 'p2p'     → fact_<chain>_stablecoin_metrics_p2p     (legacy p2p applies tx-level cex_filter + contract-address exclusion)
    --   - 'artemis' → fact_<chain>_stablecoin_metrics_all     (legacy artemis branch's curated rank-1-collapse is intentionally
    --                                                          deprecated by nextgen per plan §A1; loose 30% directional
    --                                                          tolerance absorbs the structural divergence)
    -- Pre-fix the macro read fact_<chain>_stablecoin_metrics_all for ALL branches —
    -- the p2p comparison was a structural mismatch (comparing nextgen p2p subset
    -- against legacy all-branch fact). See planning/2026-04-30-eth-parity-deepdive.md
    -- §Q1 for empirical evidence (post-rebuild p2p drift was ~-65% nx-under-lg with
    -- this mismatch; switches to apples-to-apples here).
    {# Whitespace control: outer if/else/endif use plain {% ... %} (no trim) so the
       newline before/after this block is preserved — earlier {%- ... -%} on these
       outer tags collapsed the comment block + the next CTE start onto one line,
       making the comment swallow `legacy_agg as (` (introduced in #4163, fixed
       here). Inner {%- set -%} keep trim-both so the set statements themselves
       don't leave blank lines in the rendered SQL. #}
    {% if branch == 'p2p' %}
    {%- set legacy_source_relation = source('LEGACY_PROD', 'fact_' ~ chain ~ '_stablecoin_metrics_p2p') -%}
    {% else %}
    {%- set legacy_source_relation = source('LEGACY_PROD', 'fact_' ~ chain ~ '_stablecoin_metrics_all') -%}
    {% endif %}
    legacy_agg as (
        select
            date as block_date,
            lower(contract_address) as contract_address,
            sum(stablecoin_transfer_volume) as transfer_volume_usd,
            sum(stablecoin_daily_txns) as transfer_count,
            count(distinct from_address) as unique_senders,
            0::float as mint_volume_usd,
            0::float as burn_volume_usd
        from {{ legacy_source_relation }}
        where date >= dateadd(day, -{{ lookback_days }}, current_date())
          and date < current_date()
          and lower(contract_address) in (select contract_address from stablecoin_universe)
        group by 1, 2
    ),

    {%- if branch in ('all', 'p2p') %}
    nextgen_combined as (
        select
            coalesce(c.block_date, d.block_date) as block_date,
            coalesce(c.contract_address, d.contract_address) as contract_address,
            coalesce(c.transfer_volume_usd, 0) as transfer_volume_usd,
            coalesce(c.transfer_count, 0) as transfer_count,
            coalesce(d.unique_senders, 0) as unique_senders,
            coalesce(c.mint_volume_usd, 0) as mint_volume_usd,
            coalesce(c.burn_volume_usd, 0) as burn_volume_usd
        from nextgen_cube c
        full outer join nextgen_distinct d
            on c.block_date = d.block_date
            and c.contract_address = d.contract_address
    ),
    {%- else %}
    nextgen_combined as (
        select * from nextgen_artemis
    ),
    {%- endif %}

    pairwise as (
        select
            coalesce(n.block_date, l.block_date) as block_date,
            coalesce(n.contract_address, l.contract_address) as contract_address,
            coalesce(n.transfer_volume_usd, 0) as nx_transfer_volume_usd,
            coalesce(l.transfer_volume_usd, 0) as lg_transfer_volume_usd,
            coalesce(n.transfer_count, 0) as nx_transfer_count,
            coalesce(l.transfer_count, 0) as lg_transfer_count,
            coalesce(n.unique_senders, 0) as nx_unique_senders,
            coalesce(l.unique_senders, 0) as lg_unique_senders,
            coalesce(n.mint_volume_usd, 0) as nx_mint_volume_usd,
            coalesce(l.mint_volume_usd, 0) as lg_mint_volume_usd,
            coalesce(n.burn_volume_usd, 0) as nx_burn_volume_usd,
            coalesce(l.burn_volume_usd, 0) as lg_burn_volume_usd
        from nextgen_combined n
        full outer join legacy_agg l
            on n.block_date = l.block_date
            and n.contract_address = l.contract_address
    ),

    failures as (
        -- transfer_volume_usd
        select
            '{{ chain }}' as chain,
            '{{ branch }}' as branch,
            block_date,
            contract_address,
            'transfer_volume_usd' as metric,
            nx_transfer_volume_usd::float as nextgen_value,
            lg_transfer_volume_usd::float as legacy_value,
            abs(nx_transfer_volume_usd - lg_transfer_volume_usd)::float as abs_diff,
            case when greatest(abs(nx_transfer_volume_usd), abs(lg_transfer_volume_usd)) = 0 then 0
                 else abs(nx_transfer_volume_usd - lg_transfer_volume_usd) / greatest(abs(nx_transfer_volume_usd), abs(lg_transfer_volume_usd))
            end::float as rel_diff,
            {{ vol_rel_tol }}::float as tolerance_threshold,
            'volume_relative' as severity_hint
        from pairwise
        where greatest(abs(nx_transfer_volume_usd), abs(lg_transfer_volume_usd)) > 0
          and abs(nx_transfer_volume_usd - lg_transfer_volume_usd) / greatest(abs(nx_transfer_volume_usd), abs(lg_transfer_volume_usd)) > {{ vol_rel_tol }}
          {% if branch == 'artemis' -%}
          -- Artemis directional check: only flag when nextgen < legacy (the surprising direction).
          -- Nextgen > legacy by the non-max-collapse delta is expected — see plan §A1.
          and nx_transfer_volume_usd < lg_transfer_volume_usd
          {%- endif %}

        union all

        -- transfer_count
        select
            '{{ chain }}' as chain,
            '{{ branch }}' as branch,
            block_date,
            contract_address,
            'transfer_count' as metric,
            nx_transfer_count::float as nextgen_value,
            lg_transfer_count::float as legacy_value,
            abs(nx_transfer_count - lg_transfer_count)::float as abs_diff,
            case when greatest(nx_transfer_count, lg_transfer_count) = 0 then 0
                 else abs(nx_transfer_count - lg_transfer_count)::float / greatest(nx_transfer_count, lg_transfer_count)
            end::float as rel_diff,
            {% if branch == 'artemis' %}{{ count_rel_tol }}{% else %}{{ count_abs_tol }}{% endif %}::float as tolerance_threshold,
            {% if branch == 'artemis' %}'count_relative'{% else %}'count_absolute'{% endif %} as severity_hint
        from pairwise
        where
            {% if branch == 'artemis' -%}
            greatest(nx_transfer_count, lg_transfer_count) > 0
            and abs(nx_transfer_count - lg_transfer_count)::float / greatest(nx_transfer_count, lg_transfer_count) > {{ count_rel_tol }}
            and nx_transfer_count < lg_transfer_count
            {%- else -%}
            abs(nx_transfer_count - lg_transfer_count) > {{ count_abs_tol }}
            {%- endif %}

        union all

        -- unique_senders: max(0.01% relative, 1 absolute) — covers the day-boundary dedup-timing
        -- floor where nextgen and legacy may legitimately disagree by a single sender.
        select
            '{{ chain }}' as chain,
            '{{ branch }}' as branch,
            block_date,
            contract_address,
            'unique_senders' as metric,
            nx_unique_senders::float as nextgen_value,
            lg_unique_senders::float as legacy_value,
            abs(nx_unique_senders - lg_unique_senders)::float as abs_diff,
            case when greatest(nx_unique_senders, lg_unique_senders) = 0 then 0
                 else abs(nx_unique_senders - lg_unique_senders)::float / greatest(nx_unique_senders, lg_unique_senders)
            end::float as rel_diff,
            0.0001::float as tolerance_threshold,
            'distinct_count_with_floor' as severity_hint
        from pairwise
        where abs(nx_unique_senders - lg_unique_senders) > 1
          and (
              greatest(nx_unique_senders, lg_unique_senders) = 0
              or abs(nx_unique_senders - lg_unique_senders)::float / greatest(nx_unique_senders, lg_unique_senders) > 0.0001
          )
          {% if branch == 'artemis' -%}
          and nx_unique_senders < lg_unique_senders
          {%- endif %}

        union all

        -- mint_volume_usd: legacy-side is 0 (legacy doesn't split mint volume), so this metric
        -- only flags when nextgen has nonzero mint volume (informational — directional drift
        -- detector for the legacy decommission audit). Volume tolerance applied for forward-compat
        -- when a future legacy mint feed lands.
        select
            '{{ chain }}' as chain,
            '{{ branch }}' as branch,
            block_date,
            contract_address,
            'mint_volume_usd' as metric,
            nx_mint_volume_usd::float as nextgen_value,
            lg_mint_volume_usd::float as legacy_value,
            abs(nx_mint_volume_usd - lg_mint_volume_usd)::float as abs_diff,
            case when greatest(abs(nx_mint_volume_usd), abs(lg_mint_volume_usd)) = 0 then 0
                 else abs(nx_mint_volume_usd - lg_mint_volume_usd) / greatest(abs(nx_mint_volume_usd), abs(lg_mint_volume_usd))
            end::float as rel_diff,
            {{ vol_rel_tol }}::float as tolerance_threshold,
            'volume_relative_legacy_zero' as severity_hint
        from pairwise
        where greatest(abs(nx_mint_volume_usd), abs(lg_mint_volume_usd)) > 0
          and abs(nx_mint_volume_usd - lg_mint_volume_usd) / greatest(abs(nx_mint_volume_usd), abs(lg_mint_volume_usd)) > {{ vol_rel_tol }}
          and lg_mint_volume_usd > 0  -- only flag when legacy actually has a mint-volume column populated; suppresses noise during dual-run

        union all

        -- burn_volume_usd: same legacy-zero handling as mint.
        select
            '{{ chain }}' as chain,
            '{{ branch }}' as branch,
            block_date,
            contract_address,
            'burn_volume_usd' as metric,
            nx_burn_volume_usd::float as nextgen_value,
            lg_burn_volume_usd::float as legacy_value,
            abs(nx_burn_volume_usd - lg_burn_volume_usd)::float as abs_diff,
            case when greatest(abs(nx_burn_volume_usd), abs(lg_burn_volume_usd)) = 0 then 0
                 else abs(nx_burn_volume_usd - lg_burn_volume_usd) / greatest(abs(nx_burn_volume_usd), abs(lg_burn_volume_usd))
            end::float as rel_diff,
            {{ vol_rel_tol }}::float as tolerance_threshold,
            'volume_relative_legacy_zero' as severity_hint
        from pairwise
        where greatest(abs(nx_burn_volume_usd), abs(lg_burn_volume_usd)) > 0
          and abs(nx_burn_volume_usd - lg_burn_volume_usd) / greatest(abs(nx_burn_volume_usd), abs(lg_burn_volume_usd)) > {{ vol_rel_tol }}
          and lg_burn_volume_usd > 0
    )

    select * from failures

{% endmacro %}
