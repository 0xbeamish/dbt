# Token Transfers Validation: Optimism

**Date:** 2026-03-27
**Status:** PASS

## Coverage (recent 3 days)
- Token transfer rows: 11,967,409
- Upstream decoded_events rows: 11,967,409
- Match: Yes
- Duplicates: 0

## Extraction Quality
- Transfer categories: transfer >95%, mint <3%, burn <1%
- Event names: Transfer 100%
- NULL from_address: 8,684 (0.073%)
- NULL to_address: 8,684 (0.073%)
- NULL amount_raw: 8,687 (0.073%)
- NULL cause: Nonstandard Transfer ABIs (ABI collision)

## Notes
- Classification refactored 2026-03-26: targeted Tether/Compound signatures only
- Gate macro removed — all chains enabled by default
