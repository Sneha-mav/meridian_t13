-- Gold dimensions: the "who, what, where, when" tables around the facts.
-- Every table is built from Silver only.
-- Security: a row filter on dim_customer. Phone and account balance are masked by tag-driven
-- policies on the gold schema, created in setup_governance.
-- meridian.catalog is a pipeline setting, read with ${...}. The bundle fills it with the catalog of the target.

CREATE OR REFRESH MATERIALIZED VIEW gold.dim_customer (
  customer_version_key STRING        COMMENT 'Unique key of one customer version: customer key, a dash, and the version start date.',
  customer_key         BIGINT        COMMENT 'Business key of the customer. The same for every version of that customer.',
  customer_name        STRING        COMMENT 'Customer name.',
  market_segment       STRING        COMMENT 'Market segment during this version.',
  nation_key           BIGINT        COMMENT 'Nation of the customer. Joins to dim_nation.',
  region_key           BIGINT        COMMENT 'Region of the customer. Used for row-level security.',
  phone                STRING        COMMENT 'Contact phone number. Sensitive.',
  account_balance      DECIMAL(18,2) COMMENT 'Account balance. Sensitive.',
  valid_from           DATE          COMMENT 'First day on which this version is valid.',
  valid_to             DATE          COMMENT 'Day on which the next version starts. Empty for the current version.',
  is_current           BOOLEAN       COMMENT 'True for the version that is valid today.'
)
COMMENT 'Grain: one row per version of a customer (SCD Type 2).'
TBLPROPERTIES ('quality' = 'gold')
WITH ROW FILTER ${meridian.catalog}.gov.region_filter ON (region_key, nation_key)
AS SELECT
  concat(c.customer_key, '-', date_format(c.__START_AT, 'yyyyMMdd')) AS customer_version_key,
  c.customer_key, c.customer_name, c.market_segment,
  c.nation_key, n.region_key,
  c.phone, c.account_balance,
  c.__START_AT         AS valid_from,
  c.__END_AT           AS valid_to,
  c.__END_AT IS NULL   AS is_current
FROM silver.customer_history c
LEFT JOIN silver.nations n ON n.nation_key = c.nation_key;

CREATE OR REFRESH MATERIALIZED VIEW gold.dim_nation (
  nation_key  BIGINT COMMENT 'Unique key of the nation.',
  nation_name STRING COMMENT 'Nation name.',
  region_key  BIGINT COMMENT 'Key of the region that the nation belongs to.',
  region_name STRING COMMENT 'Region name.'
)
COMMENT 'Grain: one row per nation, with its region. Shared by customers and suppliers.'
TBLPROPERTIES ('quality' = 'gold')
AS SELECT n.nation_key, n.nation_name, n.region_key, r.region_name
FROM silver.nations n
LEFT JOIN silver.regions r ON r.region_key = n.region_key;

CREATE OR REFRESH MATERIALIZED VIEW gold.dim_part (
  part_key     BIGINT        COMMENT 'Unique key of the part.',
  part_name    STRING        COMMENT 'Part name.',
  manufacturer STRING        COMMENT 'Manufacturer of the part.',
  brand        STRING        COMMENT 'Brand of the part.',
  part_type    STRING        COMMENT 'Type of the part.',
  part_size    INT           COMMENT 'Size of the part.',
  container    STRING        COMMENT 'Container the part is sold in.',
  retail_price DECIMAL(18,2) COMMENT 'Suggested retail price.'
)
COMMENT 'Grain: one row per part.'
TBLPROPERTIES ('quality' = 'gold')
AS SELECT part_key, part_name, manufacturer, brand, part_type, part_size, container, retail_price
FROM silver.parts;

CREATE OR REFRESH MATERIALIZED VIEW gold.dim_supplier (
  supplier_key    BIGINT        COMMENT 'Unique key of the supplier.',
  supplier_name   STRING        COMMENT 'Supplier name.',
  nation_key      BIGINT        COMMENT 'Nation of the supplier. Joins to dim_nation.',
  region_key      BIGINT        COMMENT 'Region of the supplier.',
  account_balance DECIMAL(18,2) COMMENT 'Account balance. Sensitive.'
)
COMMENT 'Grain: one row per supplier.'
TBLPROPERTIES ('quality' = 'gold')
AS SELECT s.supplier_key, s.supplier_name, s.nation_key, n.region_key, s.account_balance
FROM silver.suppliers s
LEFT JOIN silver.nations n ON n.nation_key = s.nation_key;

CREATE OR REFRESH MATERIALIZED VIEW gold.dim_date (
  calendar_date DATE   COMMENT 'Unique key: the calendar day.',
  year_number   INT    COMMENT 'Calendar year.',
  quarter_name  STRING COMMENT 'Year and quarter, for example 1994-Q2.',
  month_start   DATE   COMMENT 'First day of the month. Use it for monthly trends.',
  month_name    STRING COMMENT 'Month name, for example March.',
  weekday_name  STRING COMMENT 'Day name, for example Monday.'
)
COMMENT 'Grain: one row per calendar day from 1993 to 1995. Covers all order and delivery dates.'
TBLPROPERTIES ('quality' = 'gold')
AS SELECT
  d                                       AS calendar_date,
  year(d)                                 AS year_number,
  concat(year(d), '-Q', quarter(d))       AS quarter_name,
  CAST(date_trunc('MONTH', d) AS DATE)    AS month_start,
  date_format(d, 'MMMM')                  AS month_name,
  date_format(d, 'EEEE')                  AS weekday_name
FROM (SELECT explode(sequence(DATE'1993-01-01', DATE'1995-12-31', INTERVAL 1 DAY)) AS d);