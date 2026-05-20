{{ config(severity='error') }}

-- Detective test: every non-empty parent_contract_address in
-- protocol_contracts_seed must be address-shaped for its vm_type.
-- Catches column-shift bugs where descriptive text leaks into the
-- parent_contract_address column due to miscounted CSV commas
-- (triggering case: #4802, Polygon PoS Ether Bridge row, 2026-05-19).
--
-- Two-layer assertion:
--   1. Universal — no whitespace. No legitimate blockchain address contains
--      a space; the whitespace check alone would have caught #4802 and
--      closes the column-shift bug class on non-EVM rows too (SVM, TVM,
--      MoveVM, NEARVM, XRPL, STELLAR, COSMOS), where per-format regexes
--      vary too widely for a single tight pattern.
--   2. EVM-specific — strict 0x + 40 hex chars. Applied at the seed layer
--      before bronze lower()-normalization, so the regex accepts both
--      lowercase and mixed-case (EIP-55 checksummed) addresses.
--
-- Tested against the seed (not gold) so the bug is caught at CI time on
-- the smallest table, before any materialization. Empty cells in the CSV
-- land as '' after dbt seed load; trim+nullif excludes them from the
-- failure condition (most contracts legitimately have no parent).
--
-- Warehouse inherits the project-level NEXTGEN_TESTING_MEDIUM default
-- from dbt_project.yml — no per-test pin needed.

select
    protocol_code,
    chain,
    vm_type,
    contract_address,
    parent_contract_address,
    case
        when parent_contract_address like '% %' then
            'parent_contract_address contains whitespace — '
            || 'descriptive text likely leaked from description column: '
            || left(parent_contract_address, 80)
        when vm_type = 'evm'
            and not regexp_like(parent_contract_address, '^0x[0-9a-fA-F]{40}$') then
            'EVM parent_contract_address must be 0x + 40 hex chars, got: '
            || parent_contract_address
        else 'pattern violation in vm_type=' || vm_type
    end as failure_reason

from {{ ref('protocol_contracts_seed') }}

where
    nullif(trim(parent_contract_address), '') is not null
    and (
        parent_contract_address like '% %'
        or (
            vm_type = 'evm'
            and not regexp_like(parent_contract_address, '^0x[0-9a-fA-F]{40}$')
        )
    )
