{{ config(
    materialized='table',
    tags = ["sui", "bitcoin-data"]
) }}

-- Step 1: Deleted blobs after the last processed epoch
WITH BlobsDeleted AS (
  SELECT blob_id
  FROM {{ ref("fact_walrus_deleted_blobs_bigquery") }}
),

-- Step 2: Certified blobs in new epochs (excluding those deleted in same epoch)
BlobsCertified AS (
  SELECT
    c.blob_id,
    c.certified_date
  FROM {{ ref("fact_walrus_certified_blobs_bigquery") }} c 
  FULL JOIN BlobsDeleted d ON c.blob_id = d.blob_id
    AND d.blob_id IS NULL
), 

-- Step 3: Previously active blobs, excluding ones now deleted
PreviouslyActiveBlobs AS (
  SELECT
    t.blob_id,
    t.certified_date
  FROM {{ this }} t
  FULL JOIN BlobsDeleted d ON t.blob_id = d.blob_id
    AND d.blob_id IS NULL
)

-- Step 4: Combine previous active + newly certified
SELECT 
    a.blob_id,
    a.certified_date
FROM PreviouslyActiveBlobs a

UNION ALL

SELECT 
    c.blob_id,
    c.certified_date
FROM BlobsCertified c