# Telecom Customer Usage & Risk Analytics Data Warehouse

An end-to-end data warehouse and churn analytics project: raw telecom data is cleaned and loaded into an **Oracle star schema** using **Informatica PowerCenter**, scored for loyalty and churn risk, and presented in a **Power BI** dashboard that a retention team can act on directly.

![Oracle](https://img.shields.io/badge/Oracle-F80000?style=flat&logo=oracle&logoColor=white)
![Informatica](https://img.shields.io/badge/Informatica_PowerCenter-FF4D00?style=flat)
![SQL](https://img.shields.io/badge/SQL-4479A1?style=flat&logo=postgresql&logoColor=white)
![Power BI](https://img.shields.io/badge/Power_BI-F2C811?style=flat&logo=powerbi&logoColor=black)

> **Note:** the source data is synthetic. It was generated for this project, with a realistic decay pattern added for churned customers so the churn signals could be tested.

---

## Dashboard

<!-- Add your screenshots to /images and update the paths -->
![Executive Overview](images/executive_overview.png)

---

## Business Problem

Telecom operators lose recurring revenue every time a subscriber cancels, and by the time churn shows up in a monthly report, the customer is already gone. This project answers a forward-looking question:

> **Which active customers are most likely to leave next, why, and what should the retention team do about each one?**

The pipeline:
1. Consolidates customer, subscription, usage, and complaint records into a structured warehouse.
2. Scores every customer on loyalty and churn risk using behavioral (usage decline) and relational (complaint history) signals.
3. Segments customers into actionable groups (e.g. *High-Value At-Risk*, *Potential Churner*, *VIP Loyal*), each with a recommended action.
4. Surfaces everything in a Power BI dashboard.

A design rule used throughout: **a churn signal is only used if it is validated against the data first.** Several proposed signals were tested and either kept, reworked, or demoted based on the results (see [Data Quality & Validation](#data-quality--validation)).

---

## Architecture

```
 CSV sources                Informatica PowerCenter                Oracle DW                 BI
┌───────────────┐   ┌──────────────────────────────────┐   ┌─────────────────────┐   ┌───────────┐
│ Customer      │   │ 1. m_load_dimensions             │   │ DIM_CUSTOMER (SCD2) │   │           │
│ Subscription  │──▶│    SCD Type 2 customer dimension │──▶│ DIM_PLAN            │   │           │
│ Usage_Logs    │   │ 2. m_fact_usage                  │   │ DIM_REGION          │──▶│ Power BI  │
│ Complaints    │   │    customer-month fact + risk    │   │ DIM_DATE            │   │ Dashboard │
│ Plan, Region  │   │ 3. m_update_dim_customer_360     │   │ FACT_USAGE          │   │           │
└───────────────┘   │    loyalty, segment, action      │   │ FACT_HIGH_RISK_...  │   │           │
                    └──────────────────────────────────┘   │ REJ_* tables        │   └───────────┘
                                                           └─────────────────────┘
```

**Workflow order:** `m_load_dimensions` → `m_fact_usage` → `m_update_dim_customer_360`

---

## Data Sources

| Source file | Rows | Description |
|---|---|---|
| `Customer.csv` | 3,000 | Demographics, join date, status (Active / Inactive) |
| `Subscription_Records.csv` | 4,615 | Subscription history: plan, region, contract type, dates, current flag |
| `Usage_Logs.csv` | 150,000 | Minutes, SMS, data (GB), and charge per usage record |
| `Customer_Complaints.csv` | 2,272 | Complaint type, status, created/resolved dates |
| `Plan.csv` | 12 | Plan name and monthly fee, loaded as `DIM_PLAN` |
| `Region.csv` | 27 | Region names, loaded as `DIM_REGION` |

---

## Data Model (Oracle Star Schema)

| Table | Type | Grain / Notes |
|---|---|---|
| `DIM_CUSTOMER` | Dimension (**SCD Type 2**) | One row per customer *version*; `START_DATE`, `END_DATE`, `IS_CURRENT`. Also holds the customer-360 fields: loyalty score and level, segment, recommended action |
| `DIM_PLAN` | Dimension | One row per plan |
| `DIM_REGION` | Dimension | One row per region |
| `DIM_DATE` | Dimension | Daily calendar, 2024 onward |
| `FACT_USAGE` | Fact | One row per **customer per month**: minutes, data, SMS, complaints, usage trend, risk score and level |
| `FACT_HIGH_RISK_CUSTOMERS` | Fact (filtered) | Pre-filtered high-risk customer-months for the retention team |
| `REJ_*` (Customer, Plan, Region, Subscription, Usage, Complaints) | Reject tables | Rows that failed validation, with a `rejection_reason` |

Unknown-member rows (`-1` keys) exist in each dimension so facts never lose rows to a failed lookup.

---

## ETL Mappings (Informatica PowerCenter)

### 1. `m_load_dimensions`
Loads `DIM_CUSTOMER` as an **SCD Type 2** table, plus `DIM_PLAN` and `DIM_REGION`.
- Keeps only each customer's current subscription, then joins it to the customer using a **Detail Outer Join** so churned customers (no current subscription) are not dropped.
- Looks up the existing dimension row and compares status, plan, region, and name to flag rows as new, changed, or unchanged.
- Changed rows: the old row is expired (`IS_CURRENT = 'N'`, `END_DATE` set) and a new current row is inserted.

### 2. `m_fact_usage`
Aggregates 150,000 usage records to a **customer-month** grain.
- **Point-in-time lookup** against `DIM_CUSTOMER`'s `START_DATE` / `END_DATE` range, so historical usage picks up the plan and region that were valid *at that time*, even for customers who later churned.
- Joins usage to monthly complaint counts (Master Outer Join, so months without complaints are kept).
- Calculates usage trend, risk score, and risk level (Low / Medium / High).
- Routes rows by risk level to `FACT_USAGE` and `FACT_HIGH_RISK_CUSTOMERS`.

### 3. `m_update_dim_customer_360`
Customer-lifetime scoring, run last because it depends on `FACT_USAGE`.
- Aggregates lifetime revenue, usage volatility, last usage date, and **lifetime complaint count**.
- Calculates the loyalty score, loyalty level, customer segment, and recommended action.
- Updates the existing `DIM_CUSTOMER` rows.
- Built as a separate mapping because it runs at a different grain (customer-lifetime, not customer-month) and needs data that doesn't exist yet when `m_load_dimensions` runs.

---

## Loyalty Score

| Component | Max points | Basis |
|---|---|---|
| Tenure | 30 | Months since join (24+ months = full score) |
| Usage stability | 25 | Coefficient of variation of monthly data usage |
| Revenue | 25 | Average monthly revenue vs. dataset quartiles |
| Contract type | 20 | Postpaid scores higher |
| Complaint penalty | −35 | Lifetime complaint count, the strongest churn signal in the data |

A **High-Complaint override** treats any customer with 3 or more lifetime complaints as High risk, regardless of the monthly risk score. Thresholds were calibrated to the data's actual quartiles.

---

## Data Quality & Validation

| Check | Result |
|---|---|
| Current rows in `DIM_CUSTOMER` | 3,000, matching the source |
| Active customers with a current subscription | 2,552 of 2,552 |
| Inactive customers with a current subscription | 0 of 448 (correct) |
| `FACT_USAGE` load | 28,207 rows applied, 0 rejected |
| `m_update_dim_customer_360` load | 3,000 applied, 0 rejected |

**Usage decline (cohort-level average data usage):**

| Cohort | Avg. data usage |
|---|---|
| Churned, more than 90 days before churn | 1.49 GB |
| Churned, 30–90 days before churn | 1.14 GB |
| Churned, final 30 days | 0.36 GB |
| Active customers | 1.53 GB |

**Complaints vs. churn:** churned customers averaged **3.15** lifetime complaints vs. **0.34** for active customers.

**Segment validation:**

| Segment | Customers | Avg. lifetime complaints |
|---|---|---|
| High-Value At-Risk | 155 | 1.58 |
| Potential Churner | 688 | 1.50 |
| Monitor | 248 | 0.55 |
| Regular | 1,285 | 0.43 |
| Loyal Low-Usage | 334 | 0.00 |
| VIP Loyal | 36 | 0.00 |

The two at-risk segments show a **3–4x higher** complaint rate than the loyal segments. Validation queries are in [`sql/validation_queries.sql`](sql/validation_queries.sql).

---

## Key Findings

- **843 customers** fall into the two at-risk segments (*High-Value At-Risk* and *Potential Churner*).
- Complaint history is the strongest churn signal: segments flagged at-risk have 3–4x the lifetime complaints of loyal ones.
- Churned customers show a clear, steady usage decline in the 90 days before leaving, while active customers stay flat.

---

## Challenges Solved

| Problem | Cause | Fix |
|---|---|---|
| Synthetic data had no churn signal (complaint rates were nearly identical for churned and active customers) | Randomly generated data | Regenerated the data with a decay pattern anchored to each customer's churn date |
| `CUSTOMER_KEY` was NULL for ~78% of customers (only 672 of 3,000 rows applied) | The key port was wired from the wrong Lookup (`LKP_Latest_Risk`, cache of 1,346 rows) instead of `LKP_Current_Risk` | Rewired the port, so 3,000 applied and 0 rejected |
| `FACT_USAGE` had only 959 rows instead of tens of thousands | Joiner type kept every complaint-month and dropped usage rows with no complaint | Changed to a Master Outer Join, giving 28,207 rows |
| Monthly `RISK_LEVEL` did not reflect complaint history | Grain mismatch: complaints are too sparse at customer-month level | Documented as a known limitation and led the dashboard with `CUSTOMER_SEGMENT`, which uses lifetime complaints |

---

## Power BI Dashboard

| Page | Question it answers |
|---|---|
| **Executive Overview** | How big is the churn-risk problem? KPIs, segment distribution, recommended actions |
| **Usage & Revenue Trends** | How does usage differ between active and inactive customers? Revenue by region, usage by plan |
| **Churn Risk Deep-Dive** | Who should the retention team call first? Loyalty vs. tenure and a High-Value At-Risk worklist |
| **Risk Trend** | How is monthly risk distributed? (supporting view) |

---

## Repository Structure

```
.
├── sql/
│   ├── create_tables.sql          # sequences, dimensions, facts, reject tables
│   └── validation_queries.sql     # validation and sanity-check queries
├── informatica/                   # exported mappings and workflow (XML)
├── data/                          # source CSV files
├── powerbi/
│   └── Telecom_Dashboard.pbix
├── docs/
│   └── Telecom_Churn_Project_Documentation.docx
├── images/                        # dashboard screenshots
└── README.md
```

## How to Run

1. Run `sql/create_tables.sql` on an Oracle database to create the sequences, dimensions, facts, and reject tables.
2. Load the six CSV files from `data/` as source tables.
3. In Informatica PowerCenter, import the mappings and run the workflow in this order: `m_load_dimensions` → `m_fact_usage` → `m_update_dim_customer_360`.
4. Run `sql/validation_queries.sql` to check row counts and segment distributions.
5. Open `powerbi/Telecom_Dashboard.pbix` in Power BI Desktop and point it at your Oracle connection.

## Future Improvements

- Rebuild the monthly risk score in `FACT_USAGE` to weight **lifetime** complaint history, not only the current month.
- Extend the SCD2 tracking to capture plan and region history from before the first load.
- Schedule the three-mapping workflow so segments refresh on a rolling basis.

## Tech Stack

Oracle · Informatica PowerCenter · SQL · Dimensional Modeling (Star Schema, SCD Type 2) · Power BI

## Author

**Salma Sherif** · [LinkedIn](https://www.linkedin.com/in/salma-sherif-906240319) · [GitHub](https://github.com/salmaakhalifa199)
