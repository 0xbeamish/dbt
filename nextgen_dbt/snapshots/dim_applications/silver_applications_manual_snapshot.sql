{% snapshot silver_applications_manual_snapshot %}
{{
    config(
        unique_key='change_id',
        strategy='timestamp',
        updated_at='ingested_at'
    )
}}

select * from {{ ref('silver_applications_manual') }}

{% endsnapshot %}

