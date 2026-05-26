# Expand Stablecoin Universe

Stage 2.5 — translate legacy stablecoin authority into nextgen crosswalk rows before the medallion gets written.

**Position:** runs after Stage 2 (seeds + config) and before Stage 3 (medallion). Skippable only if the chain has `is_stablecoin_supported=FALSE` in `chains_seed.csv`.

**Why this stage exists:** When we onboarded Ethereum, premint and bridge addresses — the per-token-pair signals that gate Circulating vs. Total Supply — were a complete miss. They lived in legacy `fact_<chain>_stablecoin_premint_addresses` + `_bridge_addresses` + inline in `macros/stablecoins/stablecoin_metrics_automatic_labels.sql`, and were never ported to the nextgen crosswalk. Quality Hub parity surfaced the drift weeks later (crvUSD +4.30 %, USDe +11.39 %, USDT +2.39 %). This stage exists to make that miss structurally impossible for future chains.

## Invocation

This stage delegates to the standalone `expand-stablecoin-universe` skill. The orchestrator invokes it via the Skill tool — same pattern as Stage 4 → `update-schema-files`:

```
Skill(skill="expand-stablecoin-universe", args="<chain>")
```

The skill is idempotent and re-runnable. The user will typically invoke it more than once over the course of an onboarding — once during Stage 2.5, and again later as new legacy gaps or analyst input surface. Re-runs are cheap and no-op when there are no deltas.

## DONE condition

Use this proxy check in the orchestrator's state-detection step:

```sql
SELECT COUNT(*) AS n
FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS_TOKEN_RELATIONSHIPS
WHERE chain = '<chain>'
  AND (active_to IS NULL OR active_to > CURRENT_DATE)
LIMIT 10;
-- Note: the crosswalk doesn't carry an is_current flag — temporal validity is via active_from/active_to.
```

- `n > 0` → mark **DONE** (the chain has crosswalk coverage; user can re-invoke explicitly for delta refresh)
- `n = 0` → mark **READY** (if Stage 2 done) or **BLOCKED**

This is a presence check, not a completeness check. Partial coverage will report DONE; the user is expected to re-invoke `/expand-stablecoin-universe <chain>` directly if they want to sweep again. The skill itself handles the completeness logic internally.

**Exception — chain with `is_stablecoin_supported=FALSE`:** mark **SKIPPED** automatically. No stablecoin universe to expand.

## What the skill does (summary)

See `.claude/skills/expand-stablecoin-universe/SKILL.md` for the full workflow. Brief:

1. Snapshots current nextgen seed state for the chain.
2. Pulls from legacy authority: `FACT_<CHAIN>_STABLECOIN_CONTRACTS`, `_PREMINT_ADDRESSES`, `_BRIDGE_ADDRESSES`.
3. Compiles per-chain consumer models so Jinja chain conditionals resolve, greps the compiled SQL for hardcoded address literals, and fires a semantic Agent on each finding to interpret intent (catches the inline-exemption class of misses — like the FDUSD-at-Binance-peg-bridge case — without producing false positives on chains where the literal is gated to a different chain's Jinja branch).
4. Stages append-only edits to `protocol_contracts_seed.csv` + `protocol_contracts_token_relationships_seed.csv` on a feature branch.
5. Runs `dbt seed --full-refresh` locally for the two dims and validates row counts.
6. Emits a per-chain inventory doc to `nextgen_dbt/documentation/metrics/dim_tables_by_chain/<chain>.md`.
7. Opens a PR with the inventory as the body, including a manual-review queue for ambiguous rows.

## Post-stage checklist

When the user resumes the orchestrator after Stage 2.5 completes:

- [ ] Stage 2.5 PR is merged (the skill's output PR — see its title format `feat(stablecoins): expand <chain> universe`).
- [ ] Production seed rebuild has been run by the user: `dbt seed --project-dir nextgen_dbt --select gold_protocol_contracts gold_protocol_contracts_token_relationships --full-refresh --target prod`.
- [ ] No outstanding "Manual-review queue" items in the merged PR's body block other onboarding progress.

Items in the PR's manual-review queue (ambiguous `protocol_code`, conflicting `contract_type`, etc.) can be resolved in follow-up PRs without blocking the rest of onboarding — they tighten coverage but don't change the structural shape of the crosswalk.
