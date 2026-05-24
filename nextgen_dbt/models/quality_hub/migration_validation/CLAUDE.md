# CLAUDE.md — `nextgen_dbt/models/quality_hub/migration_validation`

Migration-validation vocabulary mirrors the hub-side docs in
`artemis-quality-hub/app/(hub)/migration-validation/CLAUDE.md`.

## Source Names

| Source | Meaning |
|---|---|
| `legacy` | LEGACY_PROD direct, the pre-migration production methodology. |
| `parity` | Parity cube: legacy methodology applied to the nextgen substrate. This should match `legacy` except for true port bugs or known residual source drift. |
| `nextgen` | Raw new-flow cube: the post-migration methodology target. This may intentionally diverge from legacy/parity. |
| `external` | Vendor peg used by non-transfer metrics such as stablecoin supply. |

## Three-Way Contract

Transfer-side comparison views emit long-form rows for
`source in ('legacy', 'parity', 'nextgen')`.

The old comparison-view `nextgen` source was semantically the parity cube: it
read `parity_agg_daily_evm_transfer_metrics_chain_contract_transfer_type`, not raw new-flow metrics. dbt
#4469 renames that source to `parity` and reserves `nextgen` for the raw
`agg_daily_evm_transfer_metrics_chain_contract_transfer_type` / raw labeled-view path.

Aggregate comparison cubes pivot those rows into:

- `legacy_value`
- `parity_value`
- `nextgen_value`
- pairwise A/B/C diff columns:
  - `*_lg_parity`
  - `*_lg_nx`
  - `*_parity_nx`

`status_overall` is intentionally asymmetric:

- transfer-side metrics use `status_legacy_vs_scrubbed` as the headline verdict.
- `status_legacy_vs_raw` and `status_scrubbed_vs_raw` are diagnostic only.
- balance/external metrics with no parity arm keep the legacy-vs-nextgen/external
  status behavior.

## Three-Way Drilldown Views

`vw_migration_validation_three_way_token_transfer` covers transfer_volume_all,
transfer_volume_p2p, and transfer_count.

`vw_migration_validation_three_way_dau` covers DAU separately because distinct
sender counts are not closed under SUM.

Both views emit the seven-state `join_state` enum:

- `all_three`
- `legacy_only`
- `parity_only`
- `nextgen_only`
- `legacy_methodology_missing`
- `parity_methodology_missing`
- `nextgen_methodology_missing`

They also emit three diagnostic axes:

- `*_lg_parity` for actual legacy vs parity cube
- `*_lg_nx` for actual legacy vs raw nextgen
- `*_parity_nx` for parity cube vs raw nextgen

Only the legacy-vs-parity axis rolls up into the
`migration_validation.actual_legacy_vs_parity_drift` signal. The other two axes
are drilldown context and do not drive signal status.

## Balance-Side Note

Supply and tokenholder-count remain two-way/three-source metrics without a parity
arm. The current legacy-methodology macro is transfer-specific; do not invent a
balance-side parity source without owner ratification.

Hub-side counterpart: `artemis-quality-hub/app/(hub)/migration-validation/CLAUDE.md`.
