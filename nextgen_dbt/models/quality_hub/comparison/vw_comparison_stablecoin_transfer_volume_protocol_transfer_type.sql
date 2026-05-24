{{ config(
    alias="vw_comparison_stablecoin_transfer_volume_protocol_transfer_type",
    materialized="view"
) }}

{#
    Row #14 comparison view — stablecoin transfer volume per
    (block_date, artemis_protocol_id, labeled_transfer_type). NEXTGEN-ONLY.

    No legacy mirror — legacy `fact_<chain>_stablecoin_metrics_all` has neither protocol-grain
    nor per-transfer-type decomposition. Legacy CTE absent; output emits 3 rows per key with
    legacy_value=NULL + status='info' for all arms (schema uniformity with sibling 3-arm
    views; diagnostic value is scrubbed vs raw at the cube layer).

    Sources:
      - legacy:           NULL (no precedent)
      - nextgen_scrubbed: agg_daily_evm_transfer_metrics_protocol_transfer_type.transfer_volume_usd_scrubbed
      - nextgen_raw:      same cube, .transfer_volume_usd_raw

    parity_status: nextgen_only.
#}

{%- set warn_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_protocol_transfer_type', 'warn_relative') %}
{%- set fail_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_protocol_transfer_type', 'fail_relative') %}
{%- set absolute_floor  = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_protocol_transfer_type', 'absolute_floor') %}
{%- set direction       = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_protocol_transfer_type', 'direction') %}
{%- set parity_status   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_protocol_transfer_type', 'parity_status') %}

with nextgen_scrubbed as (
    select
        block_date,
        artemis_protocol_id,
        labeled_transfer_type,
        transfer_volume_usd_scrubbed::float as value
    from {{ ref('agg_daily_evm_transfer_metrics_protocol_transfer_type') }}
    where block_date >= dateadd('day', -90, current_date)
),

nextgen_raw as (
    select
        block_date,
        artemis_protocol_id,
        labeled_transfer_type,
        transfer_volume_usd_raw::float as value
    from {{ ref('agg_daily_evm_transfer_metrics_protocol_transfer_type') }}
    where block_date >= dateadd('day', -90, current_date)
),

keys as (
    select block_date, artemis_protocol_id, labeled_transfer_type from nextgen_scrubbed
    union
    select block_date, artemis_protocol_id, labeled_transfer_type from nextgen_raw
),

paired as (
    select
        k.block_date,
        k.artemis_protocol_id,
        k.labeled_transfer_type,
        cast(null as float) as legacy_value,
        ns.value as nextgen_scrubbed_value,
        nr.value as nextgen_raw_value
    from keys k
    left join nextgen_scrubbed ns
        on  k.block_date            = ns.block_date
        and k.artemis_protocol_id   = ns.artemis_protocol_id
        and k.labeled_transfer_type = ns.labeled_transfer_type
    left join nextgen_raw nr
        on  k.block_date            = nr.block_date
        and k.artemis_protocol_id   = nr.artemis_protocol_id
        and k.labeled_transfer_type = nr.labeled_transfer_type
)

select
    block_date,
    artemis_protocol_id,
    labeled_transfer_type,
    'stablecoin_transfer_volume_protocol_transfer_type'::varchar as metric,
    'legacy'::varchar                                            as source,
    legacy_value                                                 as value,
    {{ warn_relative }}::float                                   as tolerance_relative,
    {{ absolute_floor }}::float                                  as tolerance_absolute,
    0::float                                                     as abs_diff_vs_lg,
    0::float                                                     as rel_diff_vs_lg,
    '{{ direction }}'::varchar                                   as direction,
    'unavailable'::varchar                       as status,
    '{{ parity_status }}'::varchar                               as parity_status
from paired

union all

select
    block_date,
    artemis_protocol_id,
    labeled_transfer_type,
    'stablecoin_transfer_volume_protocol_transfer_type'::varchar    as metric,
    'nextgen_scrubbed'::varchar                                     as source,
    nextgen_scrubbed_value                                          as value,
    {{ warn_relative }}::float                                      as tolerance_relative,
    {{ absolute_floor }}::float                                     as tolerance_absolute,
    coalesce(abs(nextgen_scrubbed_value - legacy_value), 0)::float  as abs_diff_vs_lg,
    coalesce(
        abs(nextgen_scrubbed_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(nextgen_scrubbed_value)), 0),
        0
    )::float                                                        as rel_diff_vs_lg,
    '{{ direction }}'::varchar                                      as direction,
    case when nextgen_scrubbed_value is null then 'unavailable' else 'legacy_missing' end::varchar as status,
    '{{ parity_status }}'::varchar                                  as parity_status
from paired

union all

select
    block_date,
    artemis_protocol_id,
    labeled_transfer_type,
    'stablecoin_transfer_volume_protocol_transfer_type'::varchar as metric,
    'nextgen_raw'::varchar                                       as source,
    nextgen_raw_value                                            as value,
    {{ warn_relative }}::float                                   as tolerance_relative,
    {{ absolute_floor }}::float                                  as tolerance_absolute,
    coalesce(abs(nextgen_raw_value - legacy_value), 0)::float    as abs_diff_vs_lg,
    coalesce(
        abs(nextgen_raw_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(nextgen_raw_value)), 0),
        0
    )::float                                                     as rel_diff_vs_lg,
    '{{ direction }}'::varchar                                   as direction,
    case when nextgen_raw_value is null then 'unavailable' else 'legacy_missing' end::varchar as status,
    '{{ parity_status }}'::varchar                               as parity_status
from paired
