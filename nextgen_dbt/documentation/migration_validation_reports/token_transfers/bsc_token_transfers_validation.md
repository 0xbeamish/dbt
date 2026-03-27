# Token Transfers Validation: BSC

**Date:** 2026-03-27
**Status:** PASS

## Coverage (recent 3 days)
- Token transfer rows: 87,210,242
- Upstream decoded_events rows: 87,210,242
- Match: Yes
- Duplicates: 0

## Extraction Quality
- Transfer categories: transfer >95%, mint <3%, burn <1%
- Event names: Transfer 100%
- NULL from_address: 31,363 (0.045%)
- NULL to_address: 31,125 (0.045%)
- NULL amount_raw: 39,295 (0.045%)
- NULL cause: Nonstandard Transfer ABIs (ABI collision)

## Notes
- Classification refactored 2026-03-26: targeted Tether/Compound signatures only
- Gate macro removed — all chains enabled by default
