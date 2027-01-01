# Databricks notebook source
# /// script
# [tool.databricks.environment]
# environment_version = "6"
# ///
# Late-delivery risk: predict at order time whether a line arrives after commit_date.
# Run as a t13_admins member, otherwise the row filter silently shrinks the training data.

# COMMAND ----------

import mlflow, pandas as pd
from mlflow import MlflowClient
from mlflow.models import infer_signature
from sklearn.compose import ColumnTransformer
from sklearn.ensemble import HistGradientBoostingClassifier
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import roc_auc_score, brier_score_loss, accuracy_score
from sklearn.pipeline import Pipeline
from sklearn.preprocessing import OneHotEncoder, StandardScaler, TargetEncoder

dbutils.widgets.text("catalog", "meridian_t13_dev")
catalog = dbutils.widgets.get("catalog")
assert spark.sql("SELECT is_account_group_member('t13_admins')").first()[0], "Need t13_admins to see all rows"

# COMMAND ----------

# Only facts known at order time. No ship_date, receipt_date or delivery_days.
df = spark.sql(f"""
SELECT l.order_key, l.line_number, l.order_date, l.region_key, l.nation_key,
       CAST(datediff(l.commit_date, l.order_date) AS DOUBLE) AS lead_days,
       CAST(l.quantity AS DOUBLE) AS quantity,
       o.order_priority, l.supplier_key, s.nation_key AS supplier_nation_key,
       CAST(l.is_late AS INT) AS is_late
FROM {catalog}.gold.fct_order_lines l
JOIN {catalog}.gold.fct_orders o ON o.order_key = l.order_key
JOIN {catalog}.gold.dim_supplier s ON s.supplier_key = l.supplier_key
""").toPandas().sort_values(["order_date", "order_key", "line_number"]).reset_index(drop=True)

CATS = ["order_priority", "nation_key", "supplier_nation_key"]
NUMS = ["lead_days", "quantity"]
FEATURES = NUMS + CATS + ["supplier_key"]

# Time split: oldest 60% train, next 20% pick the model, newest 20% final test.
d1, d2 = df.order_date.iloc[int(len(df) * .6)], df.order_date.iloc[int(len(df) * .8)]
train = df[df.order_date < d1]
valid = df[(df.order_date >= d1) & (df.order_date < d2)]
test = df[df.order_date >= d2]
print(len(df), len(train), len(valid), len(test), "late rate:", round(df.is_late.mean(), 3))

# COMMAND ----------

def build(model):
    prep = ColumnTransformer([
        ("num", StandardScaler(), NUMS),
        ("cat", OneHotEncoder(handle_unknown="ignore", sparse_output=False), CATS),
        ("sup", TargetEncoder(target_type="binary", random_state=42), ["supplier_key"]),
    ])
    return Pipeline([("prep", prep), ("model", model)])

candidates = {
    "logistic": build(LogisticRegression(C=0.1, max_iter=1000)),
    "gradient_boosting": build(HistGradientBoostingClassifier(
        max_depth=2, learning_rate=0.03, max_iter=150, random_state=42)),
}

mlflow.set_registry_uri("databricks-uc")
results = {}
for name, pipe in candidates.items():
    with mlflow.start_run(run_name=name) as run:
        pipe.fit(train[FEATURES], train.is_late)
        auc = roc_auc_score(valid.is_late, pipe.predict_proba(valid[FEATURES])[:, 1])
        mlflow.log_metric("valid_auc", auc)
        results[name] = (auc, run.info.run_id, pipe)

best = max(results, key=lambda k: results[k][0])
_, run_id, model = results[best]

# COMMAND ----------

# Final test against both baselines.
rule = LogisticRegression().fit(train[["lead_days"]], train.is_late)
scores = {
    "always_late": [1.0] * len(test),
    "days_rule": rule.predict_proba(test[["lead_days"]])[:, 1],
    best: model.predict_proba(test[FEATURES])[:, 1],
}
report = pd.DataFrame([{
    "approach": k,
    "auc": roc_auc_score(test.is_late, v),
    "accuracy": accuracy_score(test.is_late, [p >= 0.5 for p in v]),
    "brier": brier_score_loss(test.is_late, v),   # lower is better
} for k, v in scores.items()])
display(report)

# COMMAND ----------

model_name = f"{catalog}.gold.late_delivery_model"
with mlflow.start_run(run_id=run_id):
    for r in report.itertuples():
        mlflow.log_metric(f"test_auc_{r.approach}", r.auc)
    sample = train[FEATURES].head(5)
    info = mlflow.sklearn.log_model(
        model, "model",
        signature=infer_signature(sample, model.predict_proba(sample)),
        input_example=sample,
        pyfunc_predict_fn="predict_proba",
        registered_model_name=model_name,
    )
MlflowClient().set_registered_model_alias(model_name, "champion", info.registered_model_version)

# COMMAND ----------

# Batch score into a Delta table protected by the same row filter.
out = df[["order_key", "line_number", "order_date", "region_key", "nation_key", "lead_days"]].copy()
out["risk_pct"] = (model.predict_proba(df[FEATURES])[:, 1] * 100).round(1)
out["is_test_period"] = df.order_date >= d2
out["model_version"] = int(info.registered_model_version)
spark.createDataFrame(out).createOrReplaceTempView("scored")

spark.sql(f"""
CREATE TABLE IF NOT EXISTS {catalog}.gold.fct_late_risk (
  order_key BIGINT, line_number INT, order_date DATE, region_key BIGINT, nation_key BIGINT,
  lead_days DOUBLE, risk_pct DOUBLE, is_test_period BOOLEAN, model_version INT)
COMMENT 'Grain: one row per order line. Predicted risk of late delivery.'
WITH ROW FILTER {catalog}.gov.region_filter ON (region_key, nation_key)
""")
spark.sql(f"""
INSERT OVERWRITE {catalog}.gold.fct_late_risk
SELECT order_key, line_number, order_date, region_key, nation_key,
       lead_days, risk_pct, is_test_period, model_version FROM scored
""")
display(spark.table(f"{catalog}.gold.fct_late_risk").where("is_test_period").orderBy("risk_pct", ascending=False).limit(20))

# COMMAND ----------

catalog = "meridian_t13_dev"

# COMMAND ----------

import matplotlib.pyplot as plt

c = spark.sql(f"""
SELECT floor(r.risk_pct / 10) * 10 AS band,
       AVG(r.risk_pct) AS predicted,
       AVG(CAST(l.is_late AS INT)) * 100 AS actual
FROM {catalog}.gold.fct_late_risk r
JOIN {catalog}.gold.fct_order_lines l USING (order_key, line_number)
WHERE r.is_test_period
GROUP BY 1 ORDER BY 1
""").toPandas()

plt.plot(c.band, c.predicted, marker="o", label="Predicted")
plt.plot(c.band, c.actual, marker="o", label="Actually late")
plt.xlabel("Risk band (%)")
plt.ylabel("Late (%)")
plt.legend()
plt.show()

# COMMAND ----------


