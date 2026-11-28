# Optimization Findings (measured, MySQL 8.0.46)

Raw outputs: `sample_explain_output.txt`, `sample_benchmark_output.txt`. Times are `EXPLAIN ANALYZE` "actual time" on a
laptop-class Linux sandbox; yours will differ, the *relative* picture should not.

| # | Problem | Before | After | Lesson |
|---|---|---|---|---|
| 1 | Date-range filter on `Orders` | Full table scan, 7,377 rows, 1.31 ms | Index range scan, 443 rows, 0.12 ms | Index columns used in WHERE |
| 2 | `YEAR(order_date)=2025 AND MONTH(...)=12` | Scans all 7,377 index entries, 1.25 ms | Date-range predicate, 0.11 ms | Keep predicates *sargable* |
| 3 | Latest 5 orders of a customer | Single-column index then filesort | Composite `(customer_id, order_status, order_date)`: ordered read, no filesort | Equality columns first, sort column last |
| 4 | `LIKE '%Laptop%'` vs `LIKE 'Aurora%'` | Leading wildcard scans the whole index (120 rows) | Prefix search is a range scan (6 rows) | Leading wildcards defeat B-tree indexes |
| 5 | Correlated subquery (price above category average) | 0.68 ms, inner query per row | 0.32 ms with `AVG() OVER (PARTITION BY ...)` | Prefer window functions |
| 6 | Scalar `COUNT(*)` subquery per customer | 1,250 loops | Pre-aggregated derived table + join | Aggregate once, join once (times similar here because a covering index already existed) |
| 7 | `GROUP BY order_status` report | Scans whole composite index (est. 7,400 rows) + temp table | Range scan on `(order_date, order_status)` (est. 4,830 rows) | Covering indexes |
| 8 | Join + filter on December | Optimizer starts from filtered Orders and does `ref` lookups into Order_Details | Total 2.66 ms | Index join columns, filter early |
| B | 1,006,272-row benchmark, monthly store report | Full scan ≈1.0 M rows, **306 ms** | Covering index, ≈51.5 k rows, **27 ms (~11x faster)** | Benefits grow with table size |

Trade-offs: every added index slows INSERT/UPDATE/DELETE and uses disk. `idx_orders_order_date` is a left-prefix of
`idx_orders_date_status` and would be dropped on a real system (shown in the script as a comment).
