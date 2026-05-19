> **📍 Scope note:** This document is part of the legacy→parity audit (Phase 2 context). The **current ratified production-flavor design** lives at [`../flavors/`](../flavors/) — start there for the canonical view. Navigation: [`../INDEX.md`](../INDEX.md). Summary: parity ≡ legacy `_all` filter recreation; nextgen `_raw` is a new unfiltered cut; **we ship both `_raw` + `_scrubbed`**. `_artemis` and `_p2p` are marked for retirement from QH/production consumption (legacy facts retained for historical reference). Related PRs: #4724 (D1), #4727 (bootstrap), #4733 (flavor docs), #4731 (skill). See [`../sunset_decisions_log.md`](../sunset_decisions_log.md) for chronological ratifications.

---

# Cross-VM filter inconsistency — EVM vs MoveVM/SVM consumer convention

**Purpose:** flag the cross-VM consumer-side filter divergence. EVM enriched views never reference `contract_type='premint'`; MoveVM/SVM enriched views do. Same dim, two filter conventions.

**Source:** Bolton Lens 2 — nextgen architecture audit findings.

---

## Cross-VM grep result

Searched all enriched + labeled views under `nextgen_dbt/models/core/*/` for the `contract_type` filter predicate:

```
nextgen_dbt/models/core/movevm/vw_movevm_stablecoin_token_transfers_enriched.sql:84:    (pc_from.contract_type in ('treasury', 'premint')) as is_from_reserve_address,
nextgen_dbt/models/core/movevm/vw_movevm_stablecoin_token_transfers_enriched.sql:85:    (pc_to.contract_type in ('treasury', 'premint')) as is_to_reserve_address,
nextgen_dbt/models/core/movevm/vw_movevm_stablecoin_token_transfers_enriched.sql:103:     and pc_from.contract_type in ('treasury', 'premint')) as is_supply_increase_release,
nextgen_dbt/models/core/movevm/vw_movevm_stablecoin_token_transfers_enriched.sql:106:     and pc_to.contract_type in ('treasury', 'premint')) as is_supply_decrease_deposit
nextgen_dbt/models/core/movevm/vw_movevm_token_transfers_enriched.sql:78:        and pc_from.contract_type in ('treasury', 'bridge')
nextgen_dbt/models/core/movevm/vw_movevm_token_transfers_enriched.sql:87:        and pc_to.contract_type in ('treasury', 'bridge')
nextgen_dbt/models/core/svm/vw_svm_stablecoin_token_transfers_enriched.sql:75:    (pc_from.contract_type in ('treasury', 'premint')) as is_from_reserve_address,
nextgen_dbt/models/core/svm/vw_svm_stablecoin_token_transfers_enriched.sql:76:    (pc_to.contract_type in ('treasury', 'premint')) as is_to_reserve_address,
nextgen_dbt/models/core/evm/vw_evm_token_transfers_enriched.sql:87:        and pc_from.contract_type in ('treasury', 'bridge')
nextgen_dbt/models/core/evm/vw_evm_token_transfers_enriched.sql:96:        and pc_to.contract_type in ('treasury', 'bridge')
nextgen_dbt/models/core/evm/vw_evm_token_transfers_enriched.sql:123:        and pc_from.contract_type in ('treasury', 'bridge')
nextgen_dbt/models/core/evm/vw_evm_token_transfers_enriched.sql:129:        and pc_to.contract_type in ('treasury', 'bridge')
nextgen_dbt/models/core/evm/vw_evm_address_balances_enriched.sql:64:        and pc_addr.contract_type in ('treasury', 'bridge')
```

## EVM convention

EVM uses `contract_type IN ('treasury', 'bridge')` — does NOT reference `'premint'`.

Sites: `vw_evm_token_transfers_enriched.sql` lines 87, 96, 123, 129; `vw_evm_address_balances_enriched.sql` line 64. **Five sites total.**

Effect: EVM premint rows (if they existed) wouldn't be flagged as `is_supply_increase_release` / `is_supply_decrease_deposit` even though MoveVM/SVM treat premint as semantically equivalent to treasury for reserve detection.

## MoveVM convention

MoveVM uses `('treasury', 'premint')` for stablecoin-specific reserve detection (`vw_movevm_stablecoin_token_transfers_enriched.sql:84, 85, 103, 106`) AND `('treasury', 'bridge')` for non-stablecoin transfers (`vw_movevm_token_transfers_enriched.sql:78, 87`). Per-metric filter split.

## SVM convention

SVM uses `('treasury', 'premint')` for stablecoin reserve detection (`vw_svm_stablecoin_token_transfers_enriched.sql:75, 76`). Same pattern as MoveVM.

## EVM filter snippet (current state)

`vw_evm_token_transfers_enriched.sql:82-96`:

```sql
    pc_from.contract_type as from_address_type,
    -- reserve detection for FROM
    (
        coalesce(pc_from.contract_address, '') != ''
        and lower(pc_from.contract_address) = lower(tt.contract_address)
        and pc_from.contract_type in ('treasury', 'bridge')
    ) as is_from_reserve_address,
    pc_to.contract_type as to_address_type,
    -- reserve detection for TO
    (
        coalesce(pc_to.contract_address, '') != ''
        and lower(pc_to.contract_address) = lower(tt.contract_address)
        and pc_to.contract_type in ('treasury', 'bridge')
    ) as is_to_reserve_address,
```

## Recommended fix

Extend EVM enriched view predicate from `IN ('treasury', 'bridge')` to `IN ('treasury', 'bridge', 'premint')` at all 5 sites. Brings EVM to the MoveVM/SVM convention; no contract break (additive predicate). Mirrors the existing cross-VM pattern.

After fix, the 5 sites would read:

```sql
        and pc_from.contract_type in ('treasury', 'bridge', 'premint')
```

```sql
        and pc_to.contract_type in ('treasury', 'bridge', 'premint')
```

## Open question for cross-fleet synthesis

Should EVM, MoveVM, and SVM all converge on the same predicate (`treasury` + `bridge` + `premint`) for reserve-style detection? Or is per-VM differentiation legitimate? Convergence wins (cross-VM consumer simplicity, easier mental model), but per-VM differentiation may have historical reasons worth preserving.

## Cross-references

- Schema definition: [`schema.md`](schema.md)
- Data coverage gap: [`data_coverage_gaps.md`](data_coverage_gaps.md)
- Anchor-case fix (single-row remediation): [`ethena_mintingv2_misclassification.md`](ethena_mintingv2_misclassification.md)
- Recommended fix shape (3-part): [`option_x_recommendation.md`](option_x_recommendation.md)
- File-of-record: [`../../../models/core/evm/vw_evm_token_transfers_enriched.sql`](../../../models/core/evm/vw_evm_token_transfers_enriched.sql)
- Sibling files: [`../../../models/core/movevm/vw_movevm_stablecoin_token_transfers_enriched.sql`](../../../models/core/movevm/vw_movevm_stablecoin_token_transfers_enriched.sql), [`../../../models/core/svm/vw_svm_stablecoin_token_transfers_enriched.sql`](../../../models/core/svm/vw_svm_stablecoin_token_transfers_enriched.sql)
