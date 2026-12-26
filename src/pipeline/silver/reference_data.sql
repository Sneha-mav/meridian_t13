-- Silver reference data: one current row per nation, region, part and supplier (SCD Type 1).
-- If a key arrives again in a later batch, the newest row replaces the old one.

CREATE OR REFRESH MATERIALIZED VIEW silver.regions (
  CONSTRAINT region_key_present EXPECT (region_key IS NOT NULL) ON VIOLATION DROP ROW
)
COMMENT 'One row per region.'
TBLPROPERTIES ('quality' = 'silver')
AS SELECT
  try_cast(r_regionkey AS BIGINT) AS region_key,
  trim(r_name)                    AS region_name,
  batch_number, source_file
FROM bronze.region
QUALIFY row_number() OVER (PARTITION BY r_regionkey ORDER BY batch_number DESC) = 1;

CREATE OR REFRESH MATERIALIZED VIEW silver.nations (
  CONSTRAINT nation_key_present EXPECT (nation_key IS NOT NULL) ON VIOLATION DROP ROW,
  CONSTRAINT region_key_present EXPECT (region_key IS NOT NULL) ON VIOLATION DROP ROW
)
COMMENT 'One row per nation, with the region it belongs to.'
TBLPROPERTIES ('quality' = 'silver')
AS SELECT
  try_cast(n_nationkey AS BIGINT) AS nation_key,
  trim(n_name)                    AS nation_name,
  try_cast(n_regionkey AS BIGINT) AS region_key,
  batch_number, source_file
FROM bronze.nation
QUALIFY row_number() OVER (PARTITION BY n_nationkey ORDER BY batch_number DESC) = 1;

CREATE OR REFRESH MATERIALIZED VIEW silver.parts (
  CONSTRAINT part_key_present EXPECT (part_key IS NOT NULL) ON VIOLATION DROP ROW
)
COMMENT 'One row per part.'
TBLPROPERTIES ('quality' = 'silver')
AS SELECT
  try_cast(p_partkey AS BIGINT)            AS part_key,
  trim(p_name)                             AS part_name,
  trim(p_mfgr)                             AS manufacturer,
  trim(p_brand)                            AS brand,
  trim(p_type)                             AS part_type,
  try_cast(p_size AS INT)                  AS part_size,
  trim(p_container)                        AS container,
  try_cast(p_retailprice AS DECIMAL(18,2)) AS retail_price,
  p_comment                                AS part_comment,
  batch_number, source_file
FROM bronze.part
QUALIFY row_number() OVER (PARTITION BY p_partkey ORDER BY batch_number DESC) = 1;

CREATE OR REFRESH MATERIALIZED VIEW silver.suppliers (
  CONSTRAINT supplier_key_present EXPECT (supplier_key IS NOT NULL) ON VIOLATION DROP ROW
)
COMMENT 'One row per supplier.'
TBLPROPERTIES ('quality' = 'silver')
AS SELECT
  try_cast(s_suppkey AS BIGINT)        AS supplier_key,
  trim(s_name)                         AS supplier_name,
  s_address                            AS address,
  try_cast(s_nationkey AS BIGINT)      AS nation_key,
  trim(s_phone)                        AS phone,
  try_cast(s_acctbal AS DECIMAL(18,2)) AS account_balance,
  s_comment                            AS supplier_comment,
  batch_number, source_file
FROM bronze.supplier
QUALIFY row_number() OVER (PARTITION BY s_suppkey ORDER BY batch_number DESC) = 1;
