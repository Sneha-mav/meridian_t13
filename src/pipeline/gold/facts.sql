-- Gold facts: the events we measure. Two facts at two grains, sharing the same dimensions.
-- Security: both facts have a row filter on region and nation.

-- Step 1. Match each order to the customer version that was valid on the order date.
-- Both facts use this view, so an order and its lines always get the same customer version.
CREATE TEMPORARY VIEW orders_with_customer AS
SELECT
  o.order_key, o.customer_key, o.order_date, o.order_status, o.order_priority, o.total_price,
  concat(c.customer_key, '-', date_format(c.__START_AT, 'yyyyMMdd')) AS customer_version_key,
  c.nation_key,
  n.region_key
FROM silver.orders o
LEFT JOIN silver.customer_history c
  ON  c.customer_key = o.customer_key
  AND o.order_date >= c.__START_AT
  AND (o.order_date < c.__END_AT OR c.__END_AT IS NULL)
LEFT JOIN silver.nations n ON n.nation_key = c.nation_key;

-- Step 2. The order fact.
CREATE OR REFRESH MATERIALIZED VIEW gold.fct_orders (
  order_key            BIGINT        COMMENT 'Unique key of the order.',
  customer_version_key STRING        COMMENT 'Customer version valid on the order date. Joins to dim_customer.',
  customer_key         BIGINT        COMMENT 'Business key of the customer.',
  order_date           DATE          COMMENT 'Day the order was placed. Joins to dim_date.',
  nation_key           BIGINT        COMMENT 'Nation of the customer. Joins to dim_nation.',
  region_key           BIGINT        COMMENT 'Region of the customer. Used for row-level security.',
  order_status         STRING        COMMENT 'Order status: O is open, F is finished, P is partly finished.',
  order_priority       STRING        COMMENT 'Priority given to the order.',
  order_total_price    DECIMAL(18,2) COMMENT 'Order total sent by the source. Not used for net revenue.',
  CONSTRAINT customer_version_found EXPECT (customer_version_key IS NOT NULL) ON VIOLATION FAIL UPDATE,
  CONSTRAINT region_found           EXPECT (region_key IS NOT NULL)           ON VIOLATION FAIL UPDATE
)
COMMENT 'Grain: one row per order.'
TBLPROPERTIES ('quality' = 'gold')
WITH ROW FILTER ${meridian.catalog}.gov.region_filter ON (region_key, nation_key)
AS SELECT
  order_key, customer_version_key, customer_key, order_date, nation_key, region_key,
  order_status, order_priority, total_price AS order_total_price
FROM orders_with_customer;

-- Step 3. The order line fact.
CREATE OR REFRESH MATERIALIZED VIEW gold.fct_order_lines (
  order_key            BIGINT        COMMENT 'Order that the line belongs to. Joins to fct_orders.',
  line_number          INT           COMMENT 'Number of the line inside the order. Unique together with order_key.',
  customer_version_key STRING        COMMENT 'Customer version valid on the order date. Joins to dim_customer.',
  part_key             BIGINT        COMMENT 'Part that was sold. Joins to dim_part.',
  supplier_key         BIGINT        COMMENT 'Supplier of the part. Joins to dim_supplier.',
  order_date           DATE          COMMENT 'Day the order was placed. Joins to dim_date.',
  nation_key           BIGINT        COMMENT 'Nation of the customer. Joins to dim_nation.',
  region_key           BIGINT        COMMENT 'Region of the customer. Used for row-level security.',
  ship_date            DATE          COMMENT 'Day the line was shipped.',
  commit_date          DATE          COMMENT 'Day we promised to deliver.',
  receipt_date         DATE          COMMENT 'Day the customer received the line.',
  quantity             DECIMAL(18,2) COMMENT 'Number of units sold.',
  gross_amount         DECIMAL(18,2) COMMENT 'Line price before discount and tax.',
  discount_amount      DECIMAL(18,4) COMMENT 'Discount given: gross amount x discount rate.',
  net_amount           DECIMAL(18,4) COMMENT 'Net revenue: gross amount minus discount. Excludes tax.',
  delivery_days        INT           COMMENT 'Days from the order date to the receipt date.',
  is_late              BOOLEAN       COMMENT 'True when the line was received after the promised date.',
  is_returned          BOOLEAN       COMMENT 'True when the return flag is R.',
  CONSTRAINT customer_version_found EXPECT (customer_version_key IS NOT NULL) ON VIOLATION FAIL UPDATE
)
COMMENT 'Grain: one row per order line.'
TBLPROPERTIES ('quality' = 'gold')
WITH ROW FILTER ${meridian.catalog}.gov.region_filter ON (region_key, nation_key)
AS SELECT
  l.order_key,
  CAST(l.line_number AS INT)                                           AS line_number,
  o.customer_version_key, l.part_key, l.supplier_key, o.order_date, o.nation_key, o.region_key,
  l.ship_date, l.commit_date, l.receipt_date,
  CAST(l.quantity AS DECIMAL(18,2))                                    AS quantity,
  CAST(l.extended_price AS DECIMAL(18,2))                              AS gross_amount,
  CAST(l.extended_price * l.discount_rate AS DECIMAL(18,4))            AS discount_amount,
  CAST(l.extended_price * (1 - l.discount_rate) AS DECIMAL(18,4))      AS net_amount,
  datediff(l.receipt_date, o.order_date)                               AS delivery_days,
  l.receipt_date > l.commit_date                                       AS is_late,
  l.return_flag = 'R'                                                  AS is_returned
FROM silver.order_lines l
JOIN orders_with_customer o ON o.order_key = l.order_key;
