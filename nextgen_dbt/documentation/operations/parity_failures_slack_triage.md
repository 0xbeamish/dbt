# Parity Failures — Slack Triage Playbook

**Owner:** data on-call (rotation TBD post-v1).
**Channel:** `#data-platform`.
**Trigger:** weekly Dagster asset `dbt_parity` (declared in `gokustats-back-end/artemis_dagster/assets/dbt_parity.py` — pending in a follow-up PR; this doc ships ahead so the failure-path text exists when the asset lands).
**Test surface:** `nextgen_dbt/tests/metrics/compare_*_stablecoin_volume.sql` + `stablecoin_universe_drift.sql`. Severity `warn` during legacy dual-run, flips to `error` at legacy decommission per plan §1.7 step 7.

This file is the operational completion of the test failure path per Joanna I5 (#3960). The test bodies and macros are shipped in PR 1.7; the Dagster wiring + Slack post is a follow-up PR — but the message text + escalation are crystallized here so whichever engineer wires Dagster has a turnkey reference.

## Slack message template

Posted as a single message per Dagster run. One row per failed comparison.

```
:scales: *Stablecoin parity weekly run* — {{ run_started_ts }}
{{ pass_count }} pass · {{ warn_count }} warn · {{ error_count }} error · {{ skipped_count }} skipped (no nextgen mart yet)

{% if warn_count > 0 or error_count > 0 %}
*Failures (warn = severity warn during dual-run, fail = severity error post-cutover):*
| chain | branch | metric | rel diff | abs diff | severity | query |
| --- | --- | --- | --- | --- | --- | --- |
{% for row in failure_rows %}
| `{{ row.chain }}` | `{{ row.branch }}` | `{{ row.metric }}` | {{ "%.2f"|format(row.rel_diff * 100) }}% | {{ row.abs_diff }} | {{ row.severity }} | <{{ row.snowflake_query_link }}|inspect> |
{% endfor %}

*Triage owner this week:* @{{ on_call_handle }}
*Playbook:* `nextgen_dbt/documentation/operations/parity_failures_slack_triage.md`
{% endif %}
```

Plain-text rules per Peter's CLAUDE.md (no `**bold**`, no backticks in identifiers): Slack-flavored MarkdownV1 is fine for the channel post (Slack does not have the underscore-escape pain Telegram has). The Dagster sender uses `slack_resource.chat_postMessage`; pass `text` (plain) and `blocks` (rich) so phone notifications surface even if the rich blocks fail to render.

## Triage decision tree

For each failure row:

### 1. Universe drift first

If `stablecoin_universe_drift` reports any (chain, set_origin, contract_address) for the same chain as a numeric-parity failure, the numeric divergence is **likely a symptom**, not the root cause. Resolve universe drift first.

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

- During dual-run all severities are `warn` — Dagster asset stays green; only the Slack message communicates state.
- After legacy decommission (Phase 1 exit, see plan §"Phase 1 exit criteria"), severity flips to `error` in a separate PR. The Slack message format does not change; the asset starts failing.
- The `pending_nextgen_mart` tag (on aptos, katana, mantle, near, ripple, solana, stellar, sui, ton — 9 chains shipped `enabled=false` in PR 1.7) excludes those tests from the run until their nextgen sibling cube ships. They appear in the Slack post as `skipped_count` so the surface is visible week-over-week.
- `compare_polygon_stablecoin_volume` smoke-tested 2026-04-25 on dev: 129s on `NEXTGEN_EVM_MEDIUM`, 243 warn rows during dual-run (within the expected during-dual-run band; bulk are artemis-branch divergence per §A1 ratification, with the rest split across pricing-waterfall + same-block-source counts).
