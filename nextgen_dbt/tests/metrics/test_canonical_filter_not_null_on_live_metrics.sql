{{ config(severity='error') }}

-- dim_metric_catalog — canonical_filter must be non-NULL for live metrics.
--
-- NULL canonical_filter is only valid for metrics whose target cube doesn't exist
-- yet (parity_status = 'pending_phase_2'). For any metric whose canonical_view is
-- live, NULL means "no per-metric filter beyond the canonical_view's native filter"
-- — which is a convention some consumers won't read. Require a non-NULL filter
-- (use '1=1' only if genuinely tautological; prefer the actual filter expression)
-- on live metrics so the convention surfaces at test time rather than as a quiet
-- consumer footgun.
--
-- PR #3922 collapsed the 6 fees rows from '1=1' to NULL because the fees cube
-- pre-filters at build time; those rows are parity_status='pending_phase_2' and
-- the exclusion below lets them stay NULL until the fees cube lands in Phase 2.3.

select
    metric_name,
    parity_status,
    canonical_filter
from {{ ref('dim_metric_catalog') }}
where canonical_filter is null
  and parity_status not in ('pending_phase_2')
