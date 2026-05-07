{{ config(
    alias="vw_migration_validation_watermarks",
    materialized="view",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="ANALYTICS_XL",
    tags=["quality_hub", "migration_validation"]
) }}

{#
    Per-consumer watermark age — surfaces staleness ladder from CORE.REGISTRY.metadata_recency.

    Grain: (consumer_model, chain, dimension_name).
    `age_hours` measures synced_through_ts vs current_timestamp. Bands fold in via the
    threshold YAML (modules.migration_validation.watermark_age_hours.{cube_consumers,
    bridge_dim_consumers}) at agg_migration_validation_summary roll-up time.

    Cross-ref: Lens B §1.2 row 4.
#}

select
    consumer_model,
    chain,
    dimension_name,
    synced_through_ts,
    last_synced_at,
    timestampdiff('hour', synced_through_ts, current_timestamp) as age_hours,
    case
        when consumer_model in ('decoded_events', 'token_transfers') then 'cube_consumers'
        else 'bridge_dim_consumers'
    end as consumer_class
from {{ ref('int_metadata_recency') }}
