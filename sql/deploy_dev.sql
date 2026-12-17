
-- sql/deploy_dev.sql
-- Deploys a small customer pipeline into lake.dev. Safe to rerun.
-- Run as DE_ADMIN with a warehouse selected; the file does not switch role or warehouse.

-- 1. Schema
CREATE SCHEMA IF NOT EXISTS lake.dev;

-- 2. Tables: IF NOT EXISTS keeps existing data on a redeploy
--    Catalog and external volume come from the defaults set on database lake
CREATE ICEBERG TABLE IF NOT EXISTS lake.dev.customers (
  customer_id     INT,
  customer_name   STRING,
  nation          STRING,
  region          STRING,
  market_segment  STRING,
  account_balance NUMBER(12,2),
  balance_band    STRING,
  loaded_at       TIMESTAMP_NTZ(6)
);

CREATE TABLE IF NOT EXISTS lake.dev.deploy_log (
  script      STRING,
  deployed_by STRING,
  deployed_at TIMESTAMP_LTZ
);

-- 3. Code objects: OR REPLACE, because they hold no data
CREATE OR REPLACE PROCEDURE lake.dev.load_customers()
  RETURNS STRING
  LANGUAGE SQL
AS
$$
BEGIN
  MERGE INTO lake.dev.customers t
  USING (
    SELECT
      c.c_custkey           AS customer_id,
      UPPER(TRIM(c.c_name)) AS customer_name,
      n.n_name              AS nation,
      r.r_name              AS region,
      c.c_mktsegment        AS market_segment,
      c.c_acctbal           AS account_balance,
      CASE
        WHEN c.c_acctbal < 0    THEN 'NEGATIVE'
        WHEN c.c_acctbal < 5000 THEN 'STANDARD'
        ELSE 'HIGH'
      END                   AS balance_band
    FROM snowflake_sample_data.tpch_sf1.customer c
    JOIN snowflake_sample_data.tpch_sf1.nation n ON c.c_nationkey = n.n_nationkey
    JOIN snowflake_sample_data.tpch_sf1.region r ON n.n_regionkey = r.r_regionkey
  ) s
  ON t.customer_id = s.customer_id
  WHEN MATCHED THEN UPDATE SET
    customer_name   = s.customer_name,
    nation          = s.nation,
    region          = s.region,
    market_segment  = s.market_segment,
    account_balance = s.account_balance,
    balance_band    = s.balance_band,
    loaded_at       = CURRENT_TIMESTAMP()::TIMESTAMP_NTZ(6)
  WHEN NOT MATCHED THEN INSERT
    (customer_id, customer_name, nation, region, market_segment,
     account_balance, balance_band, loaded_at)
  VALUES
    (s.customer_id, s.customer_name, s.nation, s.region, s.market_segment,
     s.account_balance, s.balance_band, CURRENT_TIMESTAMP()::TIMESTAMP_NTZ(6));
  RETURN 'load_customers finished';
END;
$$;

CREATE OR REPLACE VIEW lake.dev.v_customers_by_region AS
SELECT region, COUNT(*) AS customers, SUM(account_balance) AS total_balance
FROM lake.dev.customers
GROUP BY region;

-- 4. Load the data and record the deployment
CALL lake.dev.load_customers();

INSERT INTO lake.dev.deploy_log (script, deployed_by, deployed_at)
SELECT 'deploy_dev.sql', CURRENT_USER(), CURRENT_TIMESTAMP();

-- 5. Check: EXECUTE IMMEDIATE FROM returns only this last result
SELECT
  COUNT(*)                    AS total_rows,
  COUNT(DISTINCT customer_id) AS distinct_customers,
  COUNT(DISTINCT region)      AS regions
FROM lake.dev.customers;