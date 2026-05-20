# dbt refresh selector semantics — upstream-group dependencies

## Lesson

**`dbt run --select group:X` rebuilds the models inside group X. It does NOT rebuild upstream models that live in a different group.** Upstream views and tables in other groups retain their last-deployed object definition.

If a downstream model in group X depends on a view in group Y, and a recent PR changed the view's source code in group Y, then a refresh selector that names only group X will compile the downstream model against the **stale deployed view** — not against the view's current source code. The stale view propagates through the dependency chain, and consumers see logic from an earlier point in time.

This is the most common cause of "the PR merged but my consumer still sees the old behavior."

## Concrete failure mode

`agg_daily_evm_token_supply` (group `metrics_evm`) reads from `vw_evm_address_balances_enriched` (group `evm_core`).

A PR adds a new tier to the decimals waterfall in `vw_evm_address_balances_enriched`. The model file on `main` now resolves decimals via a three-tier `coalesce(enforced, canonical, protocol_contracts_fallback)`. Without the third tier, certain CoinGecko-absent stablecoins resolve to NULL decimals → NULL `balance_native` → filtered out of the supply cube by the cube's `balance_native > 0` guard.

A subsequent operator runs:

```bash
dbt run --select group:metrics_evm group:quality_hub --full-refresh
```

The cube is rebuilt. The view is **not** — because `group:evm_core` is not in the selector. The cube's `CREATE OR REPLACE TABLE` statement runs `SELECT ... FROM gold.evm.vw_address_balances_enriched ...` against **the deployed view object**, which still reflects the pre-PR DDL. Consumers see the CoinGecko-absent stablecoins as zero supply.

The PR is merged. The macro is in `main`. The view source code in git is current. The view object in Snowflake is not.

## Selector semantics (the `+` operator)

dbt's graph operators apply to any selector method, including `group:`.

| Selector | Selects |
|---|---|
| `group:X` | Models in group X only. |
| `+group:X` | Models in group X **plus all upstream parents** (any group). |
| `group:X+` | Models in group X **plus all downstream children** (any group). |
| `+group:X+` | Models in group X **plus full upstream + downstream closure** (any group). |

The `+` prefix is the relevant operator for the upstream-group failure mode above. `+group:metrics_evm` would have pulled `vw_evm_address_balances_enriched` (and everything else upstream of `metrics_evm`) into the run, ensuring the view object is rewritten from current source code before the cube re-mat reads from it.

## Decision matrix

| Scenario | Selector | Rationale |
|---|---|---|
| Iterating on a single group; upstream is known-stable. | `group:X` | Cheapest, exact scope. Use when you know nothing upstream has changed. |
| Recent PR touched a model in a different upstream group that this group depends on. | `+group:X` | Pulls upstream into the run so the deployed object reflects the new source. |
| Recent PR touched this group and you want downstream consumers to pick up the new behavior in the same run. | `group:X+` | Pulls downstream into the run. |
| Recovering from a known cross-group regression; want to be exhaustive. | `+group:X+` | Full closure. Slowest, safest. |
| Full-refresh after a model contract change. | `+group:X --full-refresh` | The `+` ensures upstream is also rebuilt with the new contract. |

`+` is cheap relative to `--full-refresh`. For views in particular, recompiling is a metadata operation; the cost is dominated by the table re-mat downstream, which the selector forces regardless. Erring toward `+group:X` is almost always the right call.

## Pre-refresh checklist

Before launching any `dbt run --select group:X` (or `--full-refresh` variant) against prod:

1. **List the PRs that touched upstream of group X since the last full-refresh.** Any commit on `main` whose changed files include a model that is referenced (via `ref(...)`) by a model in group X. For groups with multiple upstream groups (typical for `metrics_*` and `quality_hub`), `git log --since=<last-deploy-date> -- <upstream-path>` per upstream group.
2. **For each touched upstream model, confirm the deployed object matches `main`.** The cheapest check is `INFORMATION_SCHEMA.VIEWS` for views or `INFORMATION_SCHEMA.TABLES` for tables, looking at `last_altered`. If the deployed `last_altered` predates the upstream PR's merge timestamp, the deployed object is stale.
3. **If any upstream is stale, choose the `+` form** of the selector: `+group:X` instead of `group:X`. Or chain groups explicitly: `--select group:X group:Y` where Y is the stale upstream group.
4. **For multi-stage refreshes** (e.g., Stage 1 + Stage 2 covering different groups), make sure the stage boundary doesn't truncate the upstream closure. Stage 1 = `group:upstream`; Stage 2 = `group:downstream` is safe; Stage 1 = `group:downstream` alone is not.

## Detection — how to recognize a stale-view symptom

A deployed view is stale relative to its source code when:

- A cube or downstream consumer shows logic that does not match any current branch of the source code (e.g., a filter clause that was removed in a recent PR is still being applied).
- A model's expected behavior change (per a merged PR) does not appear in the consumer, even after the consumer's full-refresh.
- `INFORMATION_SCHEMA.VIEWS.last_altered` for the view predates the merge timestamp of a PR that touched the view's source file.
- The deployed `view_definition` (from `INFORMATION_SCHEMA.VIEWS` or `GET_DDL`) contains expressions that do not appear in the model file on `main`.

If any of those signals show up: re-deploy the view first. Then re-mat the consumer.

```bash
# Re-deploy a single stale view and everything upstream of it.
dbt run --select +<view_name> --target prod

# Then re-mat the affected downstream consumer.
dbt run --select <consumer_model> --target prod
```

No `--full-refresh` is needed for the view itself — views are pure metadata. The downstream re-mat may or may not need `--full-refresh` depending on the cube's `incremental_strategy` and whether the change affects historical rows; default to incremental unless you have a reason to rebuild from scratch.

## Why this matters

The intent of dbt groups is logical grouping for ownership and orchestration. The implementation is that selectors operate over the explicitly-named groups by default — graph traversal is opt-in via the `+` prefix. This is a sharp edge: changing a view's source code in an upstream group does not propagate to downstream consumers' deployed objects unless the operator's selector reaches across the group boundary.

The failure mode is silent. The PR merges. The CI passes. The full-refresh completes without error. The consumer reads from a stale upstream object and emits incorrect numbers without raising. The only way to catch it is the discipline of the pre-refresh checklist above.

When in doubt, use `+group:X` over `group:X`. The cost of an extra view recompile is trivial; the cost of a missed upstream change is reprocessing the consumer + an analyst-visible data quality gap.
