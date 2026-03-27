# Token Transfers Validation: Polygon

**Date:** 2026-03-27
**Status:** PASS

## Coverage (recent 3 days)
- Token transfer rows: 95,918,712
- Upstream decoded_events rows: 95,918,712
- Match: Yes
- Duplicates: 0

## Extraction Quality
- Transfer categories: transfer >95%, mint <3%, burn <1%
- Event names: Transfer 100%
- NULL from_address: 3,068 (0.003%)
- NULL to_address: 3,058 (0.003%)
- NULL amount_raw: 3,085 (0.003%)
- NULL cause: Nonstandard Transfer ABIs (ABI collision)

## Notes
- Classification refactored 2026-03-26: targeted Tether/Compound signatures only
- Gate macro removed — all chains enabled by default
