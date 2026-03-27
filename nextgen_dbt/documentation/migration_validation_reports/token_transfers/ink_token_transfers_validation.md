# Token Transfers Validation: Ink

**Date:** 2026-03-27
**Status:** PASS

## Coverage (recent 3 days)
- Token transfer rows: 334,558
- Upstream decoded_events rows: 334,558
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
