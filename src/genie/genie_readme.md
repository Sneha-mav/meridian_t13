# Genie Agent: Meridian t13 Trading Assistant

Business users ask questions about Meridian Trading in plain English. The agent writes the SQL, runs it on governed Gold data and explains the answer.

The agent is set up on the Genie page in Databricks, not by the bundle. This file is the record of its settings and test results.

## 1. In short

| Item | Value |
|---|---|
| Purpose | Questions about net revenue, orders, deliveries, returns and discounts |
| Data period | Orders from 1993-01-01 to 1994-12-31 |
| Sources | One metric view and four Gold tables |


## 2. Sources

| Source in `meridian_t13.gold` | Used for |
|---|---|
| `mv_trading_kpis` | Every KPI, so that Genie and the dashboard use the same definitions |
| `fct_order_lines` | Single order lines |
| `dim_customer` | Customer names and segments |
| `dim_supplier` | Supplier questions |
| `dim_nation` | The nation and region of a supplier |

Bronze and Silver are not attached, because they hold raw or unmasked data and are closed to consumers.


## 3. Instructions

```text
# About the business
- Meridian Trading sells parts to customers in 25 nations and 5 regions. Net revenue, orders and deliveries are the main topics.
- The data covers orders from 1993-01-01 to 1994-12-31. There is no newer data.

# Which source to use
- For any KPI, use the metric view mv_trading_kpis with MEASURE(). Never average a rate or an average that is already calculated.
- Use fct_order_lines, dim_customer, dim_supplier and dim_nation only for customer names, suppliers or single order lines.
- In mv_trading_kpis, region and nation belong to the customer. For the region or nation of a supplier, join dim_supplier to dim_nation.

# KPI meanings
- Net revenue is the line price after discount, before tax. "Sales" and "revenue" mean net revenue.
- Late delivery rate is the share of order lines received after the promised date.
- Return rate is the share of order lines with return flag R.
- Show rates as percentages with one decimal. Do not add a currency symbol, because the source gives no currency.

# Code values
- Region, nation and market segment are stored in capital letters: AFRICA, AMERICA, ASIA, EUROPE, MIDDLE EAST.
- Market segments: AUTOMOBILE, BUILDING, FURNITURE, HOUSEHOLD, MACHINERY.
- Order priority: 1-URGENT, 2-HIGH, 3-MEDIUM, 4-NOT SPECIFIED, 5-LOW.

# Time
- If the user gives no period, use all the data and say that it covers 1993 and 1994.
- "Last year" means 1994, "last month" means December 1994, and "last quarter" means October to December 1994. Say which period you used.

# Out of scope
- There is no data on profit, cost, stock, employees, targets or forecasts. Say that this is not available, and suggest a question about net revenue, orders, deliveries, returns or discounts. Do not estimate it.
- Phone numbers and account balances are sensitive. Do not list them. Say that access is controlled by the data team.
- If a result is empty or has fewer regions than expected, say that the user may not have permission to see all regions.

# When to ask first
- When the user asks for the "best", "top" or "worst" customers, nations or suppliers without naming a KPI, ask which KPI they mean before you answer. For example: "Do you want to rank them by net revenue, order count or late delivery rate?"
```

## 4. Example queries

These teach the agent the correct way to answer common questions.

### Show the monthly net revenue and order count for a region

Parameter: `region`: String, for example `EUROPE`

Usage guidance: Use for a trend of any KPI over months, for one region.

```sql
SELECT order_month,
       MEASURE(net_revenue) AS net_revenue,
       MEASURE(order_count) AS order_count
FROM meridian_t13.gold.mv_trading_kpis
WHERE region_name = upper(:region)
GROUP BY order_month
ORDER BY order_month
```

### Who are the top 10 customers by net revenue in a year?

Parameter: `order_year`: Integer, for example `1994`

Usage guidance: Use when customer names are needed. One customer can have several versions, so group by customer_key.

```sql
SELECT c.customer_name, c.customer_key,
       COUNT(DISTINCT l.order_key)              AS order_count,
       CAST(SUM(l.net_amount) AS DECIMAL(18,2)) AS net_revenue
FROM meridian_t13.gold.fct_order_lines l
JOIN meridian_t13.gold.dim_customer c ON c.customer_version_key = l.customer_version_key
WHERE year(l.order_date) = :order_year
GROUP BY c.customer_name, c.customer_key
ORDER BY net_revenue DESC
LIMIT 10
```

### What is the late delivery rate by supplier nation?

Parameter: None

Usage guidance: Use for any KPI by the nation or region of the supplier, not of the customer.

```sql
SELECT n.nation_name AS supplier_nation,
       COUNT(*) AS order_lines,
       SUM(CASE WHEN l.is_late THEN 1 ELSE 0 END) / COUNT(*) AS late_delivery_rate
FROM meridian_t13.gold.fct_order_lines l
JOIN meridian_t13.gold.dim_supplier s ON s.supplier_key = l.supplier_key
JOIN meridian_t13.gold.dim_nation   n ON n.nation_key = s.nation_key
GROUP BY n.nation_name
ORDER BY late_delivery_rate DESC
```

## 5. Joins

| Left | Right | Condition | Type |
|---|---|---|---|
| fct_order_lines | dim_customer | customer_version_key = customer_version_key | Many to one |
| fct_order_lines | dim_supplier | supplier_key = supplier_key | Many to one |
| dim_supplier | dim_nation | nation_key = nation_key | Many to one |


### Questions and expected answers

#### How many orders came from customers in Europe?

```sql
SELECT MEASURE(order_count) AS order_count
FROM meridian_t13.gold.mv_trading_kpis
WHERE region_name = 'EUROPE'
```

#### What was the net revenue of the building segment in 1994?

```sql
SELECT MEASURE(net_revenue) AS net_revenue
FROM meridian_t13.gold.mv_trading_kpis
WHERE market_segment = 'BUILDING' AND order_year = 1994
```

#### Which three nations had the highest average order value in 1993?

```sql
SELECT nation_name, MEASURE(average_order_value) AS average_order_value
FROM meridian_t13.gold.mv_trading_kpis
WHERE order_year = 1993
GROUP BY nation_name
ORDER BY average_order_value DESC
LIMIT 3
```

#### In which month was the late delivery rate highest, and what was the rate?

```sql
WITH month_kpis AS (
  SELECT order_month, MEASURE(late_delivery_rate) AS late_share
  FROM meridian_t13.gold.mv_trading_kpis
  GROUP BY order_month
)
SELECT order_month, late_share FROM month_kpis ORDER BY late_share DESC LIMIT 1
```

#### What is the return rate for each supplier region?

```sql
SELECT n.region_name AS supplier_region,
       SUM(CASE WHEN l.is_returned THEN 1 ELSE 0 END) / COUNT(*) AS return_rate
FROM meridian_t13.gold.fct_order_lines l
JOIN meridian_t13.gold.dim_supplier s ON s.supplier_key = l.supplier_key
JOIN meridian_t13.gold.dim_nation   n ON n.nation_key = s.nation_key
GROUP BY n.region_name
ORDER BY return_rate DESC
```

#### Which order priority had the highest discount given in total?

```sql
SELECT order_priority, MEASURE(discount_given) AS discount_given
FROM meridian_t13.gold.mv_trading_kpis
GROUP BY order_priority
ORDER BY discount_given DESC
LIMIT 1
```





## 11. Documentation used

- [Set up a Genie Agent](https://docs.databricks.com/aws/en/genie-agents/set-up)
- [Improve Genie quality](https://docs.databricks.com/aws/en/genie-agents/tune-quality)
- [Monitor a Genie Agent](https://docs.databricks.com/aws/en/genie-agents/monitor)
