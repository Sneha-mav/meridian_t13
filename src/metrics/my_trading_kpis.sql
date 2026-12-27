-- Gold metric view: every KPI is defined once, here.
-- The job runs this file on the SQL warehouse, after the pipeline has built the Gold tables.
-- The source is the order fact. Order lines are joined as one_to_many, so Databricks adds up
-- the lines separately and an order with five lines is still counted once.

-- The job puts its parameter "catalog" between the double curly brackets, as text in quotes.
DECLARE OR REPLACE VARIABLE target_catalog STRING;
SET VAR target_catalog = {{catalog}};

-- A metric view needs full table names, and a name inside its definition cannot be a parameter.
-- So we write the statement as text, replace <catalog> in it, and then run the text.
DECLARE OR REPLACE VARIABLE view_statement STRING;
SET VAR view_statement = replace('CREATE OR REPLACE VIEW <catalog>.gold.mv_trading_kpis
WITH METRICS
LANGUAGE YAML
AS $$
version: 1.1
comment: "KPIs for Meridian Trading. Source grain: one row per order, with order lines added up separately."
source: <catalog>.gold.fct_orders

joins:
  - name: dim_customer
    source: <catalog>.gold.dim_customer
    on: dim_customer.customer_version_key = source.customer_version_key
  - name: dim_nation
    source: <catalog>.gold.dim_nation
    on: dim_nation.nation_key = source.nation_key
  - name: dim_date
    source: <catalog>.gold.dim_date
    on: dim_date.calendar_date = source.order_date
  - name: sold_lines
    source: <catalog>.gold.fct_order_lines
    on: sold_lines.order_key = source.order_key
    cardinality: one_to_many

fields:
  - name: order_date
    expr: source.order_date
    display_name: "Order date"
    comment: "Day the order was placed."
  - name: order_month
    expr: dim_date.month_start
    display_name: "Order month"
    comment: "First day of the month in which the order was placed."
    synonyms: ["month", "sales month"]
  - name: order_year
    expr: dim_date.year_number
    display_name: "Order year"
    comment: "Year in which the order was placed."
  - name: region_name
    expr: dim_nation.region_name
    display_name: "Region"
    comment: "Region of the customer."
  - name: nation_name
    expr: dim_nation.nation_name
    display_name: "Nation"
    comment: "Nation of the customer."
    synonyms: ["country"]
  - name: market_segment
    expr: dim_customer.market_segment
    display_name: "Market segment"
    comment: "Segment the customer had on the order date, not the segment they have today."
    synonyms: ["segment"]
  - name: order_priority
    expr: source.order_priority
    display_name: "Order priority"
    comment: "Priority given to the order."

measures:
  - name: net_revenue
    expr: SUM(sold_lines.net_amount)
    display_name: "Net revenue"
    comment: "Line price after discount, before tax, added up over all order lines."
    synonyms: ["revenue", "sales"]
  - name: order_count
    expr: COUNT(source.order_key)
    display_name: "Order count"
    comment: "Number of orders. Each order counts once, however many lines it has."
    synonyms: ["number of orders", "orders"]
  - name: average_order_value
    expr: MEASURE(net_revenue) / MEASURE(order_count)
    display_name: "Average order value"
    comment: "Net revenue divided by order count."
    synonyms: ["AOV"]
  - name: average_delivery_days
    expr: SUM(sold_lines.delivery_days) / COUNT(sold_lines.line_number)
    display_name: "Average delivery days"
    comment: "Average days from order date to receipt date, per order line."
    synonyms: ["delivery days", "delivery time"]
  - name: late_delivery_rate
    expr: SUM(CASE WHEN sold_lines.is_late THEN 1 ELSE 0 END) / COUNT(sold_lines.line_number)
    display_name: "Late delivery rate"
    comment: "Share of order lines received after the promised date. 0.25 means 25%."
    synonyms: ["late rate"]
  - name: return_rate
    expr: SUM(CASE WHEN sold_lines.is_returned THEN 1 ELSE 0 END) / COUNT(sold_lines.line_number)
    display_name: "Return rate"
    comment: "Share of order lines with return flag R. 0.25 means 25%."
    synonyms: ["returns"]
  - name: discount_given
    expr: SUM(sold_lines.discount_amount)
    display_name: "Discount given"
    comment: "Total discount in money: line price multiplied by discount rate."
    synonyms: ["discount"]
$$', '<catalog>', target_catalog);
EXECUTE IMMEDIATE view_statement;

-- Prove that the view can be read. If it cannot, this task fails here.
USE CATALOG IDENTIFIER(target_catalog);
SELECT MEASURE(order_count) AS order_count, MEASURE(net_revenue) AS net_revenue
FROM gold.mv_trading_kpis;