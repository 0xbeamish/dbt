# Token Transfers Validation: Tempo

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-20 | FAIL | Pipeline correct, pricing unresolved |

**Date:** 2026-03-27
**Status:** PASS

## Coverage (recent 3 days)
- Token transfer rows: 140,929
- Upstream decoded_events rows: 140,929
- Match: Yes
- Duplicates: 0

## Extraction Quality
- Transfer categories: transfer >95%, mint <3%, burn <1%
- Event names: Transfer 100%
- NULL from_address: 0 (0.000%)
- NULL to_address: 0 (0.000%)
- NULL amount_raw: 0 (0.000%)
- NULL cause: N/A (no NULLs)

## Notes
- Classification refactored 2026-03-26: targeted Tether/Compound signatures only
- Gate macro removed — all chains enabled by default
- Previous FAIL was due to unresolved pricing; pricing is out of scope for base table validation after PR #3496
