# 1B: Remediation Plan -- Addressing the Tether/Bloomberg Data Situation

**Date:** 2026-02-20
**Companion to:** `USDT_bloomberg_data_point_verification.md` (proof doc) and `1A_enrichment_plan.md` (validation guide)
**Purpose:** Phased remediation plan covering (1) immediate pipeline fixes, (2) data integrity restoration, (3) stakeholder communication, and (4) process changes to prevent recurrence.
**Audience:** CTO, Data Engineering leads

---

## Situation Summary

On Feb 19, 2026, an Artemis colleague sent a detailed USDT supply analysis PDF to a Bloomberg reporter. On Feb 20, Bloomberg published "Tether's USDT Set for Biggest Monthly Retreat Since FTX Collapse," citing Artemis as the data source. Tether is a client and <1% equity holder.

**Three concurrent issues are in play:**

| Issue | Severity | Status |
|-------|----------|--------|
| **A.** Bloomberg article shed negative light on Tether using our data | Business/relationship | Active |
| **B.** Tether's Databricks bridge_supply table has been broken since Feb 3 | High -- stakeholder data corrupted | Fix written (PR #3083), not deployed |
| **C.** Tether's Databricks symbol_chain table changed definition silently (circulating vs total) | Medium -- semantic change | No fix needed (correct behavior), but undisclosed |

**Critically:** The numbers sent to Bloomberg are accurate. They come from internal tables (transfers, balances, agg breakdowns) that are NOT affected by the bridge supply regression. The issue is not data accuracy -- it's (1) client relationship management and (2) the state of the data we share with that specific client.

---

## Phase 1: Immediate (24-48 Hours) -- ✅ COMPLETED

### 1.1 Deploy Bridge Supply Fix -- ✅ COMPLETED

**What:** Merge and deploy PR #3083 to fix the bridge supply regression.
**Why:** Tether has been receiving broken `native_usd`, `bridged_usd`, and `not_issued_usd` values since Feb 3 -- 17 days of bad data. Every hour this remains unfixed erodes trust.
**Owner:** Data Engineering
**Effort:** Low (PR is written and validated)

**Steps:**

```bash
# 1. Merge PR #3083
# 2. Full-refresh from ~/dbt/:
cd ~/dbt
dbt run -s agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver --full-refresh
dbt run -s agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18 --full-refresh
```

**Validation:** Run the regression cliff query (PROOF-REGRESSION from the proof doc). Confirm `native_usd` is continuous across Feb 3 with no cliff.

**Acceptance criteria:**
- `native_usd` for USDT on Ethereum is > $90B for all dates (not dropping to $60B-$80B post-regression)
- `bridged_usd` is large negative (~ -$5B) for all dates (not collapsing to ~$0)
- `not_issued_usd` is > $0 for all dates (not collapsing to ~$0)

### 1.2 Force Databricks Iceberg Backfill -- ✅ COMPLETED

**What:** After the Snowflake table is fixed, force a full backfill of the Iceberg table so Tether sees corrected data.
**Why:** The regular sync job only looks back 1 day (7 on Sundays). A full-refresh of the Snowflake table changes historical rows that won't be picked up by normal incremental sync.
**Owner:** Data Engineering (coordinate with Alex Kan)
**Effort:** Medium

**Options (pick one):**

| Option | Approach | Risk |
|--------|----------|------|
| A. Manual full sync | Truncate the Iceberg table and re-insert all rows | Tether sees empty table briefly; low risk if done during low-usage window |
| B. Extended lookback | Modify the Dagster job's lookback to cover the full regression window (Feb 3 - present) for one run | Surgical, no downtime, but requires code change |
| C. Wait for Sunday | The Sunday run looks back 7 days. If the fix is deployed by Thursday, the Sunday run covers Feb 3+ | Slowest but zero-effort |

**Recommendation:** Option B. Temporarily set the lookback to 30 days for one manual Dagster trigger, then revert.

```python
# In snowflake_to_databricks_share.py, temporarily change:
# merge_cutoff = dateadd('day', -1, current_date())
# to:
# merge_cutoff = dateadd('day', -30, current_date())
# Then trigger: snowflake_to_databricks_share_refresh_job
# Then revert the change.
```

### 1.3 Prepare Internal Briefing -- ✅ COMPLETED

**What:** Before any external communication, align internally on the facts.
**Why:** We need one consistent narrative before talking to Tether or responding to any inquiries.
**Owner:** CTO + Data Engineering lead + Business Development (whoever manages the Tether relationship)

**Briefing should cover:**
1. What we sent to Bloomberg (the PDF, which is accurate)
2. What Bloomberg published (accurate characterization of our data, with context added by Bloomberg)
3. What Tether can verify from their Databricks share (supply numbers match; bridge_supply is broken but fixable)
4. Timeline of the bridge_supply regression (Feb 3 - present) and fix status
5. What Tether CANNOT see in their Databricks share (transfer-level data, burn/mint analysis, address-level breakdown)

---

## Phase 2: Short-Term (1-2 Weeks) -- ✅ COMPLETED

### 2.1 Complete the 1A Enrichment -- ✅ COMPLETED

**What:** Execute all proof queries from the 1A plan. Populate actual numbers into the verification doc.
**Why:** The CTO and anyone communicating with Tether needs a fully-populated proof doc, not just SQL templates.
**Owner:** Data Engineering
**Effort:** Low-Medium (query execution + recording results)

### 2.2 Labels Pipeline Backfill (Gap 2) -- ✅ COMPLETED

**What:** Full-refresh the labels pipeline to backfill historical data for ~53 recently-added stablecoins.
**Why:** The bridge supply table (after the fix) will inherit the Gap 2 issue -- these stablecoins will be missing from historical data. This doesn't affect USDT directly, but makes the overall bridge supply table incomplete.
**Owner:** Data Engineering
**Effort:** Medium (large compute job)

```bash
# Step 1: Labels pipeline backfill
cd ~/dbt
dbt run -s agg_daily_stablecoin_breakdown_with_labels_silver --full-refresh
dbt run -s agg_daily_stablecoin_breakdown_with_labels --full-refresh

# Step 2: Re-run bridge supply after labels are backfilled
dbt run -s agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver --full-refresh
dbt run -s agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18 --full-refresh

# Step 3: Also refresh the symbol_chain table
dbt run -s agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18_silver --full-refresh
dbt run -s agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18 --full-refresh
```

**Note:** The labels silver full-refresh is the most expensive operation (UNION ALL of 25 chains, full history, warehouse `STABLECOIN_V2_LG`). Budget significant compute time and coordinate with other pipelines to avoid resource contention.

### 2.3 Stakeholder Communication (Tether) -- ✅ COMPLETED

**What:** Proactively inform Tether about (a) the bridge_supply regression and fix, and (b) the symbol_chain semantic change.
**Why:** Tether will inevitably notice the data anomalies. Being proactive establishes trust. Being reactive looks like we're hiding problems.
**Owner:** Business Development + CTO
**Effort:** Low (communication only)

**Talking points for Tether:**

1. **Bridge supply table:** "We identified a regression in the bridge supply table that has been producing incorrect component breakdowns (native_usd, bridged_usd, not_issued_usd) since February 3. The net_circulation_usd was approximately correct because the errors canceled. We have deployed a fix and are backfilling the corrected data. You should see accurate values within [timeframe]."

2. **Symbol chain table:** "As part of a pipeline optimization in early February, the supply_usd column in the symbol_chain table now reports circulating supply (excluding treasury and bridge-locked tokens) rather than total minted supply. This is a more accurate representation of actual supply available to users. The bridge_supply table continues to provide the full component breakdown (native, bridged, not_issued) for deeper analysis."

3. **Bloomberg article:** [Business decision -- CTO/BD to determine messaging. Options range from "we provide accurate public data to journalists as part of our analytics business" to "we will coordinate with stakeholders before sharing data that may affect their public perception." This is a business/relationship decision, not a data engineering one.]

### 2.4 Establish Direct S3 Validation Path -- ✅ COMPLETED

**What:** Ensure Data Engineering can query the Iceberg tables directly (S3) to verify what Tether actually sees.
**Why:** Phase 0 of the 1A plan may reveal that we can't query Iceberg from Snowflake. We need a way to validate the final delivery surface.
**Owner:** Data Engineering + Alex Kan
**Effort:** Low

**Options:**
- Mount the Iceberg external volume in Snowflake (if not already done)
- Set up a Databricks workspace with read access to the Tether schema
- Add a "last_synced" timestamp to each Iceberg table for freshness monitoring

---

## Phase 3: Medium-Term (2-4 Weeks) -- 📋 PENDING

### 3.1 Automated Tether Data Quality Monitoring -- 📋 PENDING

**What:** Add dbt tests or Dagster sensors that detect regressions in stakeholder-facing tables before they ship.
**Why:** The bridge supply regression went undetected for 13 days (Feb 3-16). Automated checks would have caught it within hours.
**Owner:** Data Engineering
**Effort:** Medium

**Proposed checks:**

| Check | Table | Logic | Alert |
|-------|-------|-------|-------|
| `native_usd` cliff detection | `bridge_supply_standard_8d737a18` | `ABS(day_over_day_change_pct) > 10%` for USDT ETH | Slack + PagerDuty |
| `bridged_usd` sign check | Same | `bridged_usd` should be < 0 for native chains | Slack |
| `not_issued_usd` zero check | Same | `not_issued_usd > 0` for chains with premint addresses | Slack |
| S2 vs S3 freshness | Both | `MAX(date)` in S2 - `MAX(date)` in S3 > 1 day | Slack |
| S2 vs S3 row count | Both | Row count differs by > 5% | Slack |
| `supply_usd` continuity | `symbol_chain_standard_8d737a18` | No day with > 20% drop for any major stablecoin | Slack |

**Implementation as dbt tests:**

```yaml
# In schema.yml for the bridge_supply model:
models:
  - name: agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18
    tests:
      - dbt_utils.expression_is_true:
          expression: "native_usd >= 0"
          config:
            where: "date = CURRENT_DATE - 1"
      - dbt_utils.expression_is_true:
          expression: "bridged_usd <= 0"
          config:
            where: "date = CURRENT_DATE - 1 AND chain_name IN ('ethereum', 'tron')"
      - dbt_utils.expression_is_true:
          expression: "ABS(net_circulation_usd - (native_usd - not_issued_usd + bridged_usd)) < 1"
          config:
            where: "date = CURRENT_DATE - 1"
```

### 3.2 Stakeholder Data Share Change Management Process -- 📋 PENDING

**What:** Establish a process for reviewing changes that affect stakeholder-facing tables before they merge.
**Why:** PR #2972 was a well-intentioned optimization (deleting a 700B+ row table) that had an unintended semantic side effect on a stakeholder table. No one caught it because there was no process to flag changes that affect stakeholder pipelines.
**Owner:** CTO + Data Engineering
**Effort:** Low

**Proposed process:**

1. **Tag stakeholder models in dbt_project.yml:**
   ```yaml
   models:
     staging:
       standard_8d737a18:
         tags: ["stakeholder:tether", "external_facing"]
   ```

2. **CI check:** Any PR that modifies a model tagged `external_facing` OR any model upstream of an `external_facing` model requires:
   - Explicit sign-off from the stakeholder relationship owner
   - Before/after comparison of at least 3 reference dates

3. **Impact analysis query:** Add a pre-merge check that traces which downstream models are affected:
   ```bash
   # Show all models downstream of a changed model
   dbt ls -s +<changed_model>+ --resource-type model | grep "standard_8d737a18"
   ```

### 3.3 Bloomberg/Press Data Sharing Policy -- 📋 PENDING

**What:** Establish clear guidelines for what data can be shared with press, who approves it, and whether stakeholders should be notified.
**Why:** This is ultimately a business decision, not a data engineering one. But the lack of a clear policy led to this situation.
**Owner:** CTO + Business Development
**Effort:** Low (policy document)

**Questions to resolve:**
- Do we notify stakeholders before sharing data about their products with press?
- Is there a review process for data analyses going to press? (Legal, BD, CTO approval?)
- Should we distinguish between "public dashboard data" (anyone can see on artemis.xyz) and "custom analyses" (prepared specifically for a journalist)?
- Do we need a disclaimer in press materials about our relationships with the entities we report on? (Bloomberg included one: "Tether holds a less than 1% equity stake in Artemis Analytics.")

---

## Phase 4: Long-Term (1-3 Months) -- 📋 PENDING

### 4.1 Expand Tether Databricks Share -- 📋 PENDING

**What:** Consider sharing additional data surfaces with Tether so they can verify claims independently.
**Why:** Currently Tether cannot verify 4 of the 7 claims sent to Bloomberg (address-level balances, burns/mints, transaction details). If they could see the underlying data, they could proactively identify discrepancies rather than learning about them from Bloomberg.
**Owner:** Business Development + Data Engineering
**Effort:** Medium-High

**Candidate additions:**

| Data | Table | Sensitivity | Recommendation |
|------|-------|-------------|----------------|
| USDT transfer-level data | `FACT_ETHEREUM_STABLECOIN_TRANSFERS` (USDT only) | Low -- USDT is their product, data is on-chain | Consider sharing |
| USDT address balances | `FACT_ETHEREUM_STABLECOIN_BALANCES` (USDT only) | Low -- same reasoning | Consider sharing |
| Premint/bridge address lists | `FACT_ETHEREUM_STABLECOIN_PREMINT_ADDRESSES` | Low -- these are Tether's own addresses | Consider sharing |
| Competitor stablecoin data | `AGG_DAILY_STABLECOIN_BREAKDOWN_SYMBOL` (non-USDT) | Medium -- competitive intelligence | Discuss with BD |
| Address labels | `DIM_ALL_ADDRESSES_LABELED_GOLD` | High -- proprietary IP | Do not share |

### 4.2 Snapshot/Audit Trail for Stakeholder Tables -- 📋 PENDING

**What:** Add snapshotting to stakeholder-facing tables so we can prove what data was available at any point in time.
**Why:** If Tether disputes our numbers, we need to show exactly what they had access to and when. The `TETHER.PROD_SNAPSHOT.EZ_TETHER_METRICS_SNAPSHOT` table already exists for one model -- extend this pattern.
**Owner:** Data Engineering
**Effort:** Medium

**Implementation:**
```yaml
# dbt snapshot configuration
snapshots:
  - name: bridge_supply_standard_8d737a18_snapshot
    relation: ref('agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18')
    strategy: timestamp
    updated_at: modified_on  # or use dbt_scd_id
    unique_key: ['date', 'chain_name', 'asset_id']
```

This creates a slowly-changing-dimension (SCD Type 2) table that records every change to every row, with `dbt_valid_from` and `dbt_valid_to` timestamps. If Tether says "on Feb 15 we saw X," we can query the snapshot to confirm or deny.

### 4.3 Reconciliation Dashboard -- 📋 PENDING

**What:** Build an internal dashboard that continuously monitors S1 vs S2 vs S3 agreement for all stakeholder data shares.
**Why:** Manual reconciliation (like the 1A plan) is a one-time exercise. A dashboard makes it continuous.
**Owner:** Data Engineering + Analytics
**Effort:** Medium-High

---

## Risk Register

| Risk | Likelihood | Impact | Mitigation |
|------|-----------|--------|-----------|
| Tether discovers bridge_supply regression independently before we disclose | High (they monitor this data) | High -- looks like we were hiding it | Phase 1.3: Proactive disclosure |
| Bloomberg writes a follow-up citing our data again | Medium | Medium -- depends on framing | Phase 3.3: Press policy |
| Bridge supply fix introduces new regression | Low (validated against Nov 2025 production data) | High | Phase 1.1: Validation queries after deploy |
| Labels backfill fails or is prohibitively expensive | Low | Medium -- Gap 2 persists | Can accept the gap (Option C from investigation doc) |
| Iceberg sync job continues failing after fix | Medium | Medium -- Tether still sees stale data | Phase 3.1: Automated freshness monitoring |
| Tether requests raw transfer data we don't currently share | Medium | Low -- business decision | Phase 4.1: Evaluate expansion |

---

## Timeline Summary

| Week | Phase | Key Deliverables |
|------|-------|-----------------|
| **Week 0 (now)** | Phase 1 | PR #3083 deployed, Iceberg backfilled, internal briefing complete |
| **Week 1** | Phase 2 | 1A enrichment complete (actual numbers), Tether communication sent, Gap 2 backfill started |
| **Week 2** | Phase 2 cont. | Gap 2 backfill complete, S3 validation path established |
| **Weeks 3-4** | Phase 3 | Automated monitoring live, change management process documented, press policy drafted |
| **Months 2-3** | Phase 4 | Snapshot tables, reconciliation dashboard, expanded data share (if approved) |

---

## Decision Log

Track key decisions as they're made:

| Date | Decision | Decided By | Context |
|------|----------|-----------|---------|
| 2026-02-20 | [Pending] Deploy PR #3083 | | Bridge supply fix |
| 2026-02-20 | [Pending] Communication approach for Tether | | Proactive vs reactive |
| 2026-02-20 | [Pending] Press data sharing policy | | Bloomberg situation |
| | | | |
