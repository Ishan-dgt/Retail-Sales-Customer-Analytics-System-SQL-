# Step-by-Step: Running the Project in MySQL Workbench

**Requirements:** MySQL Server 8.0.16 or newer (CHECK constraints, window functions, CTEs, `EXPLAIN ANALYZE` need
8.0), MySQL Workbench 8.0. Check with `SELECT VERSION();`.

## A. One-time setup
1. Install MySQL Server + Workbench (MySQL Installer on Windows). Remember the `root` password.
2. Open Workbench → click your local connection (usually `Local instance MySQL80`) → enter the password.
3. If you see "Error 1418 ... log_bin_trust_function_creators" when creating procedures, run once:
   `SET GLOBAL log_bin_trust_function_creators = 1;`

## B. Build the database (run in this exact order)
For each file: **File → Open SQL Script… → choose the file → click the lightning-bolt icon (⚡ Execute All)**.
Wait for "Action Output" to show green ticks before opening the next file.

| Step | File | What you should see |
|---|---|---|
| 1 | `database/create_database.sql` | `retail_bi` database created |
| 2 | `database/create_tables.sql` | `SHOW TABLES` lists 10 tables |
| 3 | `database/insert_data.sql` | Row counts: Customers 1250, Products 120, Orders 7377, Order_Details 15723, Payments 7377, Inventory 1299, Returns 698, Stores 12, Employees 77, Categories 30 (takes a few seconds) |
| 4 | `views/create_views.sql` | 6 views with row counts |
| 5 | `triggers/create_triggers.sql` | list of 6 triggers |
| 6 | `procedures/sp_place_order.sql`, `sp_process_return.sql`, `sp_customer_summary.sql`, `sp_monthly_sales_report.sql`, `sp_refresh_rfm_segments.sql` | no output = success |
| 7 | `triggers/trigger_tests.sql` | 8 rows, all `PASS` (data is rolled back, nothing changes) |

> **Large-file tip:** if `insert_data.sql` seems slow, it is normal (≈1 MB of INSERTs). If Workbench complains about
> "max_allowed_packet", run `SET GLOBAL max_allowed_packet = 67108864;` and reconnect.

## C. Run the analysis (any order)
Always run each file with **Execute All** in ONE tab - several scripts set the variable `@as_of` at the top.

| File | Contents |
|---|---|
| `queries/basic_queries.sql` | 12 basic queries |
| `queries/intermediate_queries.sql` | 15 intermediate queries |
| `queries/advanced_queries.sql` | RFM, CLV, cohorts, churn, window functions, recursive CTEs |
| `queries/business_analysis.sql` | 33 business questions |

Tip: to run ONE query, put the cursor inside it and press **Ctrl+Enter** (Cmd+Enter on Mac) - it runs the statement
under the cursor. Use the result-grid tabs at the bottom to switch between result sets.

## D. Stored-procedure demos
`procedures/procedure_tests.sql` places a real test order and return (they are committed). To reset afterwards, re-run
steps 2-6. `procedures/transactions_demo.sql` is safe (everything is rolled back).

## E. Optimization labs
1. Re-run steps 2-4 first to get a clean database (so "BEFORE" plans have no extra indexes).
2. Run `optimization/explain_and_indexing.sql`. In Workbench, `EXPLAIN` results appear in the grid; for a visual plan
   click **Query → Explain Current Statement** (the icon with the magnifier).
3. Optional: `optimization/benchmark_scale_up.sql` builds a temporary 1-million-row table (≈ 30-60 s), measures a
   report before/after an index, then drops it.
Compare your output with `optimization/sample_explain_output.txt` (numbers differ slightly per machine).

## F. Command-line alternative
```bash
cd Retail-Business-Intelligence-SQL
mysql -u root -p < run_all.sql          # builds everything incl. trigger self-test
mysql -u root -p retail_bi < queries/business_analysis.sql
```

## G. Troubleshooting
| Problem | Fix |
|---|---|
| `ERROR 3819 Check constraint ... violated` while loading | You are on MySQL < 8.0.16 or edited data; re-run steps 2-3 |
| `ERROR 1055 ... only_full_group_by` in your own queries | Every non-aggregated SELECT column must appear in GROUP BY |
| `Unknown database 'retail_bi'` | Run step 1; or add `USE retail_bi;` |
| Procedures: `ERROR 1418` | `SET GLOBAL log_bin_trust_function_creators = 1;` |
| Numbers differ from `Business_Insights.md` | You re-ran `procedure_tests.sql` (adds a 2026 order and moves the as-of date). Reset with steps 2-6 |
| Want to regenerate data | `python3 dataset/generate_data.py` (same seed = identical data) |
