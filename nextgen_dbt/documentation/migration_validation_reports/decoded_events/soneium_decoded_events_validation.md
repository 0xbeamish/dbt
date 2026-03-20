# Decoded Events Validation: Soneium

**Date:** 2026-03-18
**Status:** PASS
**Schema version:** v2 (no classification columns -- decoupled to views)

## Coverage
- Date range: 2024-12-03 to 2026-03-17 (468 days)
- Total rows: 1,056,552,112 decoded / 1,177,120,594 source (89.7% decode coverage)
- Date gaps: 2 dates (2024-12-05, 2024-12-07) -- confirmed missing in source too (no events on chain those days)

## Join Completeness
- Decoded vs dim-matchable diff: **0 on all 7 dates checked**
- Missing decoded events: **0**
- Orphan rows: **0**

## Decode Quality
- Success rate: **99.89%** (4,475 failures out of 4,064,780 in 3-day window)
- Top failing events: AccountCreated (6,739), NftSettingsSet (868), Message (596), ReceivedMessage (316), Executed (225) over 7-day window

## Event Category Breakdown (3-day window)
| Category | Type | Count | Pct |
|---|---|---|---|
| token_transfer | erc20_transfer | 6,631,188 | 56.05% |
| other | other | 4,590,762 | 38.80% |
| swap | generic_swap | 304,740 | 2.58% |
| approval | single_approval | 294,142 | 2.49% |
| approval | all_approval | 10,131 | 0.09% |
| token_transfer | nonstandard_burn | 4 | 0.00% |

## Data Integrity
- NULL critical columns: **All clean** (0 NULLs across 8 columns checked)
- Duplicates: **0**
- Hash chain integrity: **Verified** (0 mismatches)

## Metadata
- Recency watermark: 2026-03-18 05:15:15.832
- Last synced: 2026-03-18 17:07:40.351

## Notes
- Soneium is a large chain (~1.18B source events) with strong decode coverage at 89.7%
- The ~10.3% of source events not in decoded_events are events whose topic_0 has no match in the events dimension (not decodeable)
- All dim-matchable rows are present in decoded_events (0 diff on every date checked)
- Decode failures are minimal (0.11%) and concentrated in a handful of event types (AccountCreated, NftSettingsSet, Message)
