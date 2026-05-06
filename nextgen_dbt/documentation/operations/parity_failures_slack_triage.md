# Parity Failures — Slack Triage Playbook

**Owner:** data on-call (rotation TBD post-v1).
**Channel:** `#data-platform`.
**Trigger:** **daily** Dagster asset `dbt_parity` declared in `gokustats-back-end/artemis_dagster/assets/dbt_parity.py` (gokustats PR #5478, paired with the metric-pair index YAML in dbt PR #4089). Sensor-driven downstream of `daily_nextgen_metrics_job` so the asset reads cubes that have just been refreshed.

**Two parity surfaces** — they are distinct and have different cadence + triggers:

1. **`dbt_parity` Dagster asset (this playbook's primary trigger).** YAML-index-driven; reads `nextgen_dbt/contracts/metrics_parity_index.yml`, substitutes `<DATE_RANGE_*>` and `<CONTRACT_LIST>` placeholders, runs both legacy + nextgen queries against Snowflake, posts the Slack message documented below. Daily, automatic, ETH-scoped first (broader chains as the rollout progresses).
2. **dbt test surface** — `nextgen_dbt/tests/metrics/compare_*_stablecoin_volume.sql` (per-chain × branch) + `stablecoin_universe_drift.sql` + the new `compare_*_consumer_aggregate.sql` family (dbt PR #4090). Gated behind `var('run_legacy_comparison', false)`, so they run via ad-hoc `dbt test --select tag:metrics_parity --vars '{"run_legacy_comparison": true}'` rather than on the daily cube schedule. Severity `warn` during legacy dual-run, flips to `error` at legacy decommission per plan §1.7 step 7.

The two surfaces overlap deliberately — the dbt-test surface gives test-CI coverage and dual-run blast-radius detection; the Dagster asset gives the daily Slack signal with `abs_diff_usd` context. **Universe-drift triage (§Triage decision tree §1) lives on the dbt-test surface, not on the asset** — `stablecoin_universe_drift.sql` is a dbt test, not a YAML index entry; if a numeric parity failure surfaces in the Slack post, the on-call has to run that dbt test separately to confirm whether the divergence is universe drift or a real numeric bug. Future iteration may fold universe drift into the Dagster asset; out of scope for v1.

This file is the operational completion of the test failure path per Joanna I5 (#3960). The Dagster asset lands in gokustats PR #5478 alongside the YAML index in dbt PR #4089; this doc updates with the actual cadence + Slack format.

## Slack message template

Posted as a single message per Dagster run by `dbt_parity`. One row per failed comparison.

```
:scales: *Stablecoin parity run* — chain=`{{ chain }}`, window={{ date_start }}..{{ date_end }}
{{ pass_count }} pass · {{ warn_count }} warn · {{ fail_count }} fail · {{ skipped_count }} skipped

{% if warn_count > 0 or fail_count > 0 %}
*Failures (warn = severity warn during dual-run, fail = severity error post-cutover):*
| metric | branch | severity | rel diff | abs diff | abs $ | owner |
| --- | --- | --- | --- | --- | --- | --- |
{% for row in failure_rows %}
| `{{ row.metric_name }}` | `{{ row.branch or '—' }}` | `{{ row.severity }}` | {{ "%.3f"|format(row.rel_diff * 100) }}% | {{ row.abs_diff }} | {{ row.abs_diff_usd_formatted }} | {{ row.owner_on_failure or '—' }} |
{% endfor %}

*Run:* <https://artemis.dagster.cloud/runs/{{ run_id }}|View Dagster run>
*Playbook:* `nextgen_dbt/documentation/operations/parity_failures_slack_triage.md`
{% endif %}
```

The `abs $` column (the asset emits as `abs_diff_usd`) is per Joanna §A3 — for ETH-scale headline volumes ($50–100B/day on USDT-Ethereum), a raw numeric `abs diff` like `1500000000` is hard to read at a glance. The asset formats it as `$X.YYB` / `$X.YYM` / `$X.YYK` for the table cell. USD-denominated metrics carry the column; count metrics (txns, DAU) render `—`.

Three decimals chosen because tolerances down to 0.001% (per `compare_stablecoin_volume_for_branch.sql:51`, `vol_rel_tol=0.001`) would round to 0.00% with `%.2f`, hiding whether the failure was a hair over or an order of magnitude over.

Plain-text rules per Peter's CLAUDE.md (no `**bold**`, no backticks in identifiers): Slack-flavored MarkdownV1 is fine for the channel post (Slack does not have the underscore-escape pain Telegram has). The Dagster sender uses `slack_sdk.WebClient.chat_postMessage`; pass `text` (plain) and `blocks` (rich) so phone notifications surface even if the rich blocks fail to render.

## Triage decision tree

For each failure row in the Slack post:

### 1. Universe drift first (run the dbt test)

`stablecoin_universe_drift.sql` is a **dbt test, not part of the `dbt_parity` Dagster asset**. The asset uses the `<CONTRACT_LIST>` placeholder resolved from `gold_protocol_contracts WHERE asset_class='stablecoin' AND chain='<chain>' AND is_current=TRUE`, which mirrors the dim universe — but if the dim disagrees with legacy's `fact_<chain>_stablecoin_metrics_all` contract set, the asset's queries can return different totals than the dbt-test surface expects. Confirm by running:

```bash
dbt test --project-dir nextgen_dbt --select stablecoin_universe_drift --vars '{"run_legacy_comparison": true}' --target prod
```

(Per `~/dbt/CLAUDE.md` "Repository Structure" — sub-projects run from the repo root with `--project-dir`, not by `cd`-ing into the sub-directory.)

If the test reports any (chain, set_origin, contract_address) for the same chain as a numeric-parity failure in the Slack post, the numeric divergence is **likely a symptom**, not the root cause. Resolve universe drift first.

- `set_origin = 'legacy_only'` — contract is in legacy `fact_<chain>_stablecoin_metrics_all` but not in `gold_protocol_contracts WHERE asset_class='stablecoin' AND is_current=TRUE`. Either:
  - The dim deprecated a stablecoin and legacy hasn't caught up. **Action:** wait one week; re-check.
  - A new stablecoin is on legacy but not yet classified in the dim. **Action:** ping Bolton — the protocol_contracts SCD2 needs a row for this contract.
- `set_origin = 'nextgen_only'` — contract is currently classified stablecoin in the dim but absent from legacy `fact_<chain>_stablecoin_metrics_all`. Either:
  - Newly-classified contract; legacy `fact_<chain>_stablecoin_contracts` seed hasn't been updated. **Action:** file an issue against the legacy stablecoin_contracts seed; tag stablecoin-product owner.
  - Misclassification in dim (rare). **Action:** ping Bolton to audit the SCD2 row.

### 2. Numeric divergence by metric

| Metric | Branch | Likely cause when over tolerance |
|---|---|---|
| `transfer_volume_usd` | `all` / `p2p` | Pricing drift (`waterfall_stablecoin_prices` vs nextgen `vw_evm_token_transfers_labeled.amount_usd`). Compare a single (chain, contract, date) row across the two pricing chains. |
| `transfer_volume_usd` | `artemis` | Tolerance is 30% relative; nextgen *exceeding* legacy by up to 30% is expected (non-max-collapse delta per §A1). Test only fires when `nextgen < legacy` — flagging the surprising direction. **Action:** root-cause the drop. Likely candidates: token-transfer extraction missed events; pricing fallback returning NULL; chain enable_facts misconfigured. |
| `transfer_count` | `all` / `p2p` | 0-absolute tolerance — any drift is real. Compare row counts at the (date, contract) grain across cube and `vw_evm_token_transfers_labeled` to localize. |
| `transfer_count` | `artemis` | 30% relative; only flags `nextgen < legacy`. Same root-cause investigation as artemis volume. |
| `unique_senders` | any | `MAX(0.01% rel, 1 abs)` — single-sender drift is noise and won't fire. >1 absolute is real; localize with a `COUNT(DISTINCT from_address)` on both sides at (chain, contract, date). |
| `mint_volume_usd` / `burn_volume_usd` | any | Legacy `fact_<chain>_stablecoin_metrics_all` does not split mints/burns; legacy-side is hard-coded 0 in the macro and the test only fires when `legacy_value > 0`. So **this metric should never fire today**. If it does, legacy schema changed — re-read `stablecoin_metrics_all.sql` to confirm columns; update the macro accordingly. |

### 3. Localize via Snowflake query history

Each failure row in the Slack post links to the Snowflake query that produced it (Dagster injects `?queryId=...`). Pull the query, swap the chain × contract for the failing pair, narrow `block_date` to a single date, and rerun. Compare the 5-metric aggregate side by side.

For pricing-drift suspects: the nextgen pricing chain is `vw_evm_token_transfers_labeled.amount_usd` ← `fact_evm_token_transfers.amount_usd` ← `coingecko_token_prices_*` (waterfall lives in `nextgen_dbt/macros/pricing/`). Compare that to legacy's `waterfall_stablecoin_prices('c', 'd')` macro in `dbt/macros/stablecoins/`.

## Escalation

| Persistence | Escalation |
|---|---|
| 1 week | Triage owner investigates; expected to root-cause + post a status reply. No external escalation. |
| 2 weeks | Triage owner files a GitHub issue tagged `parity-fail` against the appropriate repo (`dbt` for transformation, `gokustats-back-end` for pipeline, dim repo for SCD2). |
| 4 weeks | **Blocks §1.7 cutover-gate sign-off** per plan. Lumbergh notified; decision required from Chris on whether to (a) extend dual-run, (b) delay legacy decommission, or (c) accept the divergence and document. |

## Operational notes

- The `dbt_parity` asset itself **succeeds** even if individual metric pairs warn or fail — the Slack post is the signal, the Dagit asset run stays green during dual-run. Asset-run failure is reserved for infrastructure issues (Snowflake unreachable, index file missing, malformed YAML); those route through the existing `slack_on_run_failure_sensor` to `#data-alerts`.
- During dual-run all severities surface as `warn` — failures with `parity_status: parity_warn` in the YAML render `warn`; only `parity_status: parity_error` renders `fail`. After legacy decommission (Phase 1 exit, see plan §"Phase 1 exit criteria"), entries flip to `parity_error` in a separate PR; the Slack message format does not change.
- **`parity_status` enum** (per `nextgen_dbt/documentation/contracts/metrics_parity_index.md`): `parity_warn` (compared, drift counted), `parity_drift_known` (informational, expected directional drift), `pending_phase_2` (skipped silently with reason `cube_not_enabled` until the per-phase enable-PR), `nextgen_only` (sanity-only, no legacy compare). The asset short-circuits `pending_phase_2` + `nextgen_only` at entry — they appear in the Slack post as `skipped_count`.
- The `pending_nextgen_mart` tag on the **dbt-test surface** (aptos, katana, mantle, near, ripple, solana, stellar, sui, ton — 9 chains shipped `enabled=false` in PR 1.7) excludes those compare tests from `dbt test` runs until their nextgen sibling cube ships. The Dagster asset's analog is `parity_status: pending_phase_2` in the YAML index.
- `compare_polygon_stablecoin_volume` smoke-tested 2026-04-25 on dev: 129s on `NEXTGEN_EVM_MEDIUM`, 243 warn rows during dual-run (within the expected during-dual-run band; bulk are artemis-branch divergence per §A1 ratification, with the rest split across pricing-waterfall + same-block-source counts). Asset queries on the same warehouse run sub-60s for the ETH-only window per dev smoke tests.

## Cross-references

- Index file: `nextgen_dbt/contracts/metrics_parity_index.yml` (dbt PR #4089).
- Index docs: `nextgen_dbt/documentation/contracts/metrics_parity_index.md` — placeholder convention, `parity_status` enum, behavior contract per status.
- Asset code: `gokustats-back-end/artemis_dagster/assets/dbt_parity.py` (gokustats PR #5478).
- Asset job + sensor: `gokustats-back-end/artemis_dagster/jobs/nextgen_transform_jobs/metrics_jobs.py` — `dbt_parity_job` triggered by `dbt_parity_sensor` after `daily_nextgen_metrics_job`.
