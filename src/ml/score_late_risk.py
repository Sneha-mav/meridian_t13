# Databricks notebook source
# /// script
# [tool.databricks.environment]
# environment_version = "6"
# ///
# Score only lines that have no risk score yet, with the champion model. No training.
import mlflow
from mlflow import MlflowClient

dbutils.widgets.text("catalog", "meridian_t13_dev")
catalog = dbutils.widgets.get("catalog")
assert spark.sql("SELECT is_account_group_member('t13_admins')").first()[0], "Need t13_admins to see all rows"

mlflow.set_registry_uri("databricks-uc")
name = f"{catalog}.gold.late_delivery_model"
version = int(MlflowClient().get_model_version_by_alias(name, "champion").version)
model = mlflow.sklearn.load_model(f"models:/{name}/{version}")

df = spark.sql(f"""
SELECT l.order_key, l.line_number, l.order_date, l.region_key, l.nation_key,
       CAST(datediff(l.commit_date, l.order_date) AS DOUBLE) AS lead_days,
       CAST(l.quantity AS DOUBLE) AS quantity,
       o.order_priority, l.supplier_key, s.nation_key AS supplier_nation_key
FROM {catalog}.gold.fct_order_lines l
JOIN {catalog}.gold.fct_orders o ON o.order_key = l.order_key
JOIN {catalog}.gold.dim_supplier s ON s.supplier_key = l.supplier_key
LEFT ANTI JOIN {catalog}.gold.fct_late_risk r
  ON r.order_key = l.order_key AND r.line_number = l.line_number
""").toPandas()
print("new lines:", len(df))

# COMMAND ----------

if len(df):
    features = ["lead_days", "quantity", "order_priority", "nation_key", "supplier_nation_key", "supplier_key"]
    df["risk_pct"] = (model.predict_proba(df[features])[:, 1] * 100).round(1)
    spark.createDataFrame(df).createOrReplaceTempView("new_scores")
    spark.sql(f"""
    INSERT INTO {catalog}.gold.fct_late_risk
      (order_key, line_number, order_date, region_key, nation_key,
       lead_days, risk_pct, is_test_period, model_version)
    SELECT order_key, line_number, order_date, region_key, nation_key,
           lead_days, risk_pct, true, {version} FROM new_scores
    """)
