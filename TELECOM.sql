-- =========================================================
-- SEQUENCES (surrogate keys)
-- =========================================================
CREATE SEQUENCE SEQ_DATE_KEY START WITH 1 INCREMENT BY 1;
CREATE SEQUENCE SEQ_CUSTOMER_KEY START WITH 1 INCREMENT BY 1;
CREATE SEQUENCE SEQ_PLAN_KEY START WITH 1 INCREMENT BY 1;
CREATE SEQUENCE SEQ_REGION_KEY START WITH 1 INCREMENT BY 1;
CREATE SEQUENCE SEQ_USAGE_KEY START WITH 1 INCREMENT BY 1;

-- =========================================================
-- DIM_DATE
-- =========================================================
CREATE TABLE DIM_DATE (
    date_key        NUMBER(10)      PRIMARY KEY,
    full_date       DATE            NOT NULL,
    month           NUMBER(2)       NOT NULL,
    month_name      VARCHAR2(20)    NOT NULL,
    quarter         NUMBER(1)       NOT NULL,
    year            NUMBER(4)       NOT NULL
);

INSERT INTO DIM_DATE (
    date_key,
    full_date,
    month,
    month_name,
    quarter,
    year
)
SELECT
    TO_NUMBER(TO_CHAR(d, 'YYYYMMDD')) AS date_key,
    d AS full_date,
    EXTRACT(MONTH FROM d) AS month,
    TO_CHAR(d, 'Month') AS month_name,
    TO_NUMBER(TO_CHAR(d, 'Q')) AS quarter,
    EXTRACT(YEAR FROM d) AS year
FROM (
    SELECT DATE '2024-01-01' + LEVEL - 1 AS d
    FROM DUAL
    CONNECT BY LEVEL <= 1461
)
WHERE NOT EXISTS (
    SELECT 1
    FROM DIM_DATE
    WHERE DIM_DATE.date_key = TO_NUMBER(TO_CHAR(d, 'YYYYMMDD'))
);

COMMIT;


SELECT
    MIN(FULL_DATE),
    MAX(FULL_DATE),
    COUNT(*)
FROM DIM_DATE;


-- =========================================================
-- DIM_REGION
-- =========================================================
CREATE TABLE DIM_REGION (
    region_key      NUMBER(10)      PRIMARY KEY,
    region_id       NUMBER(10)      NOT NULL,     -- natural key from source
    region_name     VARCHAR2(50)    NOT NULL
);

-- =========================================================
-- DIM_PLAN
-- =========================================================
CREATE TABLE DIM_PLAN (
    plan_key        NUMBER(10)      PRIMARY KEY,
    plan_id         NUMBER(10)      NOT NULL,     -- natural key from source
    plan_name       VARCHAR2(50)    NOT NULL,
    monthly_fee     NUMBER(10,2)    NOT NULL
);

-- =========================================================
-- DIM_CUSTOMER (SCD Type 2)
-- =========================================================
CREATE TABLE DIM_CUSTOMER (
    customer_key    NUMBER(10)      PRIMARY KEY,
    customer_id     NUMBER(10)      NOT NULL,
    customer_name   VARCHAR2(100),
    gender          VARCHAR2(20),
    age             NUMBER(3),
    status          VARCHAR2(20),
    plan_tier       VARCHAR2(20),                -- NOT NULL removed
    region_key      NUMBER(10),                  -- NOT NULL removed
    start_date      DATE            NOT NULL,
    end_date        DATE,
    is_current      CHAR(1)         DEFAULT 'Y' NOT NULL,
    CONSTRAINT fk_dimcust_region FOREIGN KEY (region_key)
        REFERENCES DIM_REGION(region_key)
);

CREATE INDEX idx_dimcust_natural_key ON DIM_CUSTOMER(customer_id, is_current);

ALTER TABLE DIM_CUSTOMER RENAME COLUMN PLAN_TIER TO PLAN_KEY;
ALTER TABLE DIM_CUSTOMER MODIFY PLAN_KEY NUMBER(10);

ALTER TABLE DIM_CUSTOMER ADD (
  TENURE_MONTHS         NUMBER(10),
  AVG_MONTHLY_REVENUE   NUMBER(10),
  TOTAL_REVENUE_CLEAN   NUMBER(10),
  COMPLAINT_COUNT_CLEAN NUMBER(10),
  LOYALTY_SCORE         NUMBER(10),
  LOYALTY_LEVEL         VARCHAR2(20),
  VALUE_TIER            VARCHAR2(10),
  CUSTOMER_SEGMENT      VARCHAR2(30),
  RECOMMENDED_ACTION    VARCHAR2(30)
);
-- =========================================================
-- FACT_USAGE (grain: one row per customer per month)
-- =========================================================
CREATE TABLE FACT_USAGE (
    usage_key           NUMBER(10)      PRIMARY KEY,
    date_key             NUMBER(10)      NOT NULL,
    customer_key         NUMBER(10)      NOT NULL,
    plan_key             NUMBER(10)      NOT NULL,
    region_key           NUMBER(10)      NOT NULL,
    total_minutes        NUMBER(10,2),
    total_data_mb         NUMBER(12,2),
    total_sms            NUMBER(10),
    complaint_count      NUMBER(5),
    usage_trend_score    NUMBER(5,2),
    risk_score           NUMBER(5,2),
    risk_level           VARCHAR2(20),
    CONSTRAINT fk_factusage_date FOREIGN KEY (date_key)
        REFERENCES DIM_DATE(date_key),
    CONSTRAINT fk_factusage_customer FOREIGN KEY (customer_key)
        REFERENCES DIM_CUSTOMER(customer_key),
    CONSTRAINT fk_factusage_plan FOREIGN KEY (plan_key)
        REFERENCES DIM_PLAN(plan_key),
    CONSTRAINT fk_factusage_region FOREIGN KEY (region_key)
        REFERENCES DIM_REGION(region_key)
);

-- =========================================================
-- FACT_HIGH_RISK_CUSTOMERS (filtered subset, same grain)
-- =========================================================
CREATE TABLE FACT_HIGH_RISK_CUSTOMERS (
    usage_key           NUMBER(10)      PRIMARY KEY,
    date_key             NUMBER(10)      NOT NULL,
    customer_key         NUMBER(10)      NOT NULL,
    plan_key             NUMBER(10)      NOT NULL,
    region_key           NUMBER(10)      NOT NULL,
    total_minutes        NUMBER(10,2),
    total_data_mb         NUMBER(12,2),
    total_sms            NUMBER(10),
    complaint_count      NUMBER(5),
    usage_trend_score    NUMBER(5,2),
    risk_score           NUMBER(5,2),
    risk_level           VARCHAR2(20),
    CONSTRAINT fk_facthr_date FOREIGN KEY (date_key)
        REFERENCES DIM_DATE(date_key),
    CONSTRAINT fk_facthr_customer FOREIGN KEY (customer_key)
        REFERENCES DIM_CUSTOMER(customer_key),
    CONSTRAINT fk_facthr_plan FOREIGN KEY (plan_key)
        REFERENCES DIM_PLAN(plan_key),
    CONSTRAINT fk_facthr_region FOREIGN KEY (region_key)
        REFERENCES DIM_REGION(region_key)
);



--------- REJECTED TABLES -----------


CREATE TABLE REJ_CUSTOMER (
    customer_id       NUMBER(10),
    customer_name     VARCHAR2(100),
    gender            VARCHAR2(20),
    age               NUMBER(10),          -- widened, since invalid values (999, -5) may not fit NUMBER(3)
    registration_date VARCHAR2(30),        -- kept as VARCHAR2, since rejected rows may have unparseable/mixed-format dates
    status            VARCHAR2(30),
    rejection_reason  VARCHAR2(200)
);

CREATE TABLE REJ_PLAN (
    plan_id           NUMBER(10),
    plan_name         VARCHAR2(50),
    monthly_fee       NUMBER(10,2),
    rejection_reason  VARCHAR2(200)
);

CREATE TABLE REJ_REGION (
    region_id         NUMBER(10),
    region_name       VARCHAR2(50),
    rejection_reason  VARCHAR2(200)
);

CREATE TABLE REJ_SUBSCRIPTION (
    subscription_id   NUMBER(10),
    customer_id       NUMBER(10),
    plan_id           NUMBER(10),
    region_id         NUMBER(10),
    event_date        VARCHAR2(30),
    event_type        VARCHAR2(30),
    previous_plan_id  NUMBER(10),
    current_plan_id   NUMBER(10),
    monthly_fee       NUMBER(10,2),
    contract_type     VARCHAR2(20),
    rejection_reason  VARCHAR2(200)
);

CREATE TABLE REJ_USAGE (
    usage_id          NUMBER(10),
    customer_id       NUMBER(10),
    usage_date        VARCHAR2(30),
    call_minutes      NUMBER(10),
    data_usage_mb     NUMBER(12),
    sms_count         NUMBER(10),
    voice_calls       NUMBER(10),
    rejection_reason  VARCHAR2(200)
);

CREATE TABLE REJ_COMPLAINTS (
    complaint_id      NUMBER(10),
    customer_id       NUMBER(10),
    complaint_date    VARCHAR2(30),
    complaint_type    VARCHAR2(50),
    resolution_status VARCHAR2(20),
    resolution_days   NUMBER(10),
    rejection_reason  VARCHAR2(200)
);


SELECT * FROM dim_customer;
SELECT * FROM dim_date;
SELECT * FROM dim_plan;
SELECT * FROM dim_region;

CREATE OR REPLACE VIEW VW_LATEST_RISK AS
SELECT f.CUSTOMER_KEY, f.RISK_SCORE, f.RISK_LEVEL
FROM FACT_USAGE f
INNER JOIN (
    SELECT CUSTOMER_KEY, MAX(DATE_KEY) AS MAX_DATE_KEY
    FROM FACT_USAGE
    GROUP BY CUSTOMER_KEY
) latest
  ON f.CUSTOMER_KEY = latest.CUSTOMER_KEY
 AND f.DATE_KEY = latest.MAX_DATE_KEY;

SELECT * FROM VW_LATEST_RISK;



SELECT MIN(customer_id), MAX(customer_id), COUNT(*) FROM DIM_Customer;

SELECT customer_id, COUNT(*) FROM dim_Customer GROUP BY customer_id HAVING COUNT(*) > 1;


select * from dim_plan;
select * from dim_region;




-- see just the SCD-versioned customers (both old and new rows)
SELECT * FROM DIM_CUSTOMER WHERE CUSTOMER_ID IN (
  SELECT CUSTOMER_ID FROM DIM_CUSTOMER GROUP BY CUSTOMER_ID
) ORDER BY CUSTOMER_ID, CUSTOMER_KEY;



select * from fact_usage;
select * from rej_usage;

TRUNCATE TABLE REJ_SUBSCRIPTION;
TRUNCATE TABLE REJ_CUSTOMER;
TRUNCATE TABLE REJ_PLAN;
TRUNCATE TABLE REJ_REGION;
TRUNCATE TABLE DIM_CUSTOMER;
TRUNCATE TABLE FACT_USAGE;
TRUNCATE TABLE FACT_HIGH_RISK_CUSTOMERS;

UPDATE DIM_CUSTOMER 
SET END_DATE = TO_DATE('12/31/9999','MM/DD/YYYY') 
WHERE END_DATE IS NULL AND IS_CURRENT = 'Y';
COMMIT;


 INSERT INTO DIM_CUSTOMER (
    CUSTOMER_KEY, CUSTOMER_ID, CUSTOMER_NAME, GENDER, AGE, STATUS,
    PLAN_KEY, REGION_KEY, START_DATE, END_DATE, IS_CURRENT
) VALUES (
    -1, -1, 'Unknown Customer', 'Unknown', 0, 'Unknown',
    -1, -1, TO_DATE('2024-01-01','YYYY-MM-DD'), TO_DATE('9999-12-31','YYYY-MM-DD'), 'Y'
);
COMMIT;


INSERT INTO DIM_PLAN
(
    PLAN_KEY,
    PLAN_ID,
    PLAN_NAME,
    MONTHLY_FEE
)
VALUES
(
    -1,
    -1,
    'Unknown Plan',
    0
);

COMMIT;

INSERT INTO DIM_REGION
(
    REGION_KEY,
    REGION_ID,
    REGION_NAME
)
VALUES
(
    -1,
    -1,
    'Unknown Region'
);
SELECT *
FROM DIM_PLAN
WHERE PLAN_KEY = -1;

SELECT *
FROM DIM_REGION
WHERE REGION_KEY = -1;


UPDATE DIM_CUSTOMER SET STATUS = 'Unknown' WHERE CUSTOMER_KEY = -1;


# Oracle Validation Queries — Telecom Churn Project

## 1. Row counts and referential completeness

-- Total current customers (expect 3,001)
SELECT COUNT(*) FROM DIM_CUSTOMER WHERE IS_CURRENT = 'Y';

-- Placeholder/unknown row exists separately (expect 1, CUSTOMER_ID = -1)
SELECT CUSTOMER_KEY, CUSTOMER_ID, CUSTOMER_NAME
FROM DIM_CUSTOMER WHERE CUSTOMER_ID = -1;

-- No duplicate current rows per customer (expect 0 rows returned)
SELECT CUSTOMER_ID, COUNT(*)
FROM DIM_CUSTOMER
WHERE IS_CURRENT = 'Y'
GROUP BY CUSTOMER_ID
HAVING COUNT(*) > 1;

-- FACT_USAGE row count (expect ~28,207)
SELECT COUNT(*) FROM FACT_USAGE;

-- FACT_USAGE distinct customers covered (expect close to 3,000)
SELECT COUNT(DISTINCT CUSTOMER_KEY) FROM FACT_USAGE;
```

## 2. Subscription consistency

```sql
-- Every Active customer has exactly one current subscription (expect 2,552 = Active count)
SELECT COUNT(*) FROM DIM_CUSTOMER c
WHERE c.IS_CURRENT = 'Y' AND c.STATUS = 'Active'

-- 1. How big is the "Unknown" problem, exactly? (the thing we just spotted in the region chart)
SELECT 
    CASE WHEN CUSTOMER_KEY = -1 THEN 'Unknown/Unmatched' ELSE 'Real Customer' END AS match_status,
    COUNT(*) AS row_count,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 1) AS pct_of_total
FROM FACT_USAGE
GROUP BY CASE WHEN CUSTOMER_KEY = -1 THEN 'Unknown/Unmatched' ELSE 'Real Customer' END;

-- 2. Same check, but for PLAN_KEY / REGION_KEY specifically
SELECT 
    SUM(CASE WHEN PLAN_KEY = -1 THEN 1 ELSE 0 END) AS unmatched_plan,
    SUM(CASE WHEN REGION_KEY = -1 THEN 1 ELSE 0 END) AS unmatched_region,
    SUM(CASE WHEN CUSTOMER_KEY = -1 THEN 1 ELSE 0 END) AS unmatched_customer,
    COUNT(*) AS total_rows
FROM FACT_USAGE;

-- 3. CUSTOMER_SEGMENT distribution (sanity check vs. the 66.8/19.2/14.1 split validated earlier)
SELECT CUSTOMER_SEGMENT, COUNT(*), 
       ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 1) AS pct
FROM DIM_CUSTOMER
WHERE IS_CURRENT = 'Y' AND CUSTOMER_KEY != -1
GROUP BY CUSTOMER_SEGMENT
ORDER BY COUNT(*) DESC;

-- 4. COMPLAINT_COUNT_CLEAN validation: at-risk segments should run noticeably higher
SELECT CUSTOMER_SEGMENT, 
       ROUND(AVG(COMPLAINT_COUNT_CLEAN), 2) AS avg_complaints,
       ROUND(AVG(LOYALTY_SCORE), 1) AS avg_loyalty_score
FROM DIM_CUSTOMER
WHERE IS_CURRENT = 'Y' AND CUSTOMER_KEY != -1
GROUP BY CUSTOMER_SEGMENT
ORDER BY avg_complaints DESC;

-- 5. RISK_LEVEL vs CUSTOMER_SEGMENT cross-check (the Q&A point about why they differ)
SELECT f.RISK_LEVEL, c.CUSTOMER_SEGMENT, COUNT(*) 
FROM FACT_USAGE f
JOIN DIM_CUSTOMER c ON f.CUSTOMER_KEY = c.CUSTOMER_KEY
WHERE c.IS_CURRENT = 'Y' AND f.CUSTOMER_KEY != -1
GROUP BY f.RISK_LEVEL, c.CUSTOMER_SEGMENT
ORDER BY f.RISK_LEVEL, COUNT(*) DESC;