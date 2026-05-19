{#
    BRONZE: reads raw_stellar_balances (view → crypto_stellar_dbt.account_balances__daily_agg).
    Source partition: day DATE DAY. The view renames `day` → `closed_at_date`
    so callers use the same partition-key name across the medallion.

    SDF splits balance into 4 components (trustline + offer + liquidity_pool +
    contract). We project the sum as canonical `balance` per (day, address,
    asset) and preserve the component breakdown in additional_chain_metadata.

    NOTE: previous_balance + daily_net_flow_native were intentionally removed
    from this layer. The naive `LAG(balance) OVER (...)` had a ratchet bug —
    for a partition D, the day-D+lookback run was the last one to touch D,
    and at that point D was the *oldest* day in the CTE window so LAG
    returned NULL → NULL got stamped permanently into D's partition. Result:
    every Bronze row would eventually store NULL for previous_balance /
    daily_net_flow_native, breaking any downstream stablecoin in/out-flow
    metric that reads them. Recompute at Silver or in a metric model with
    full history in scope — see slice 5.
#}

{% set lookback_days = get_lookback_days() %}
{% set bootstrap_days = var('bootstrap_days', 7) %}
{% set max_anchor = get_max_timestamp(this, 'closed_at_date', partition_filter_lookback_days=90) %}

{# unique_key is documentation-only — dbt-bigquery insert_overwrite replaces
   whole partitions and never consults the key. Listed here for reviewers. #}
{{ config(
    materialized="incremental",
    incremental_strategy="insert_overwrite",
    partition_by={"field": "closed_at_date", "data_type": "date"},
    cluster_by=["address", "contract_address"],
    unique_key=["closed_at_date", "address", "asset_code", "asset_issuer", "contract_id"],
    require_partition_filter=true,
    maximum_bytes_billed=34359738368
) }}

with src as (
    select
        closed_at_date,
        account_id,
        asset_type,
        asset_code,
        asset_issuer,
        contract_id,
        liquidity_pool_balance,
        offer_balance,
        trustline_balance,
        contract_balance,
        current_timestamp() as ingested_at
    from {{ ref("raw_stellar_balances") }}
    {% if max_anchor and is_incremental() %}
    where closed_at_date >= date_sub(date '{{ max_anchor }}', interval {{ lookback_days }} day)
    {% else %}
    where closed_at_date >= date_sub(current_date(), interval {{ bootstrap_days }} day)
    {% endif %}
)
select
    closed_at_date,
    account_id as address,
    contract_id,
    asset_type,
    asset_code,
    asset_issuer,

    case
        when asset_type = 'native' then 'native'
        when contract_id is not null then contract_id
        when asset_code is not null and asset_issuer is not null
            then concat(asset_code, '-', asset_issuer)
        else null
    end as contract_address,

    case
        when asset_type = 'native' then 'XLM'
        else asset_code
    end as symbol,

    coalesce(liquidity_pool_balance, 0) + coalesce(offer_balance, 0)
        + coalesce(trustline_balance, 0) + coalesce(contract_balance, 0) as balance,

    to_json_string(struct(
        coalesce(liquidity_pool_balance, 0) as liquidity_pool_balance,
        coalesce(offer_balance, 0) as offer_balance,
        coalesce(trustline_balance, 0) as trustline_balance,
        coalesce(contract_balance, 0) as contract_balance
    )) as additional_chain_metadata,

    'stellar' as chain,
    'stellar' as vm_type,
    to_hex(md5(concat('stellar', '|', 'stellar'))) as artemis_chain_id,
    'sdf_hubble' as source_system,
    concat(cast(closed_at_date as string), '|', account_id, '|',
           coalesce(contract_id, asset_code || '-' || asset_issuer, 'native')) as source_unique_id,
    to_hex(md5(array_to_string([
        cast(closed_at_date as string),
        account_id,
        coalesce(contract_id, ''),
        coalesce(asset_code, ''),
        coalesce(asset_issuer, ''),
        cast(coalesce(liquidity_pool_balance, 0) + coalesce(offer_balance, 0)
             + coalesce(trustline_balance, 0) + coalesce(contract_balance, 0) as string)
    ], '|'))) as source_row_hash,

    ingested_at,
    current_timestamp() as updated_at
from src
{# Drop rows where contract_address would synthesize to NULL (fall-through
   on the CASE above: asset_type != 'native' AND contract_id is null AND
   asset_code/asset_issuer pair incomplete). NULL contract_address would
   collapse distinct (address, asset) keys at the iceberg-producer MERGE,
   silently deduping — reviewer flag PR #4498 finding #1. #}
where
    asset_type = 'native'
    or contract_id is not null
    or (asset_code is not null and asset_issuer is not null)
