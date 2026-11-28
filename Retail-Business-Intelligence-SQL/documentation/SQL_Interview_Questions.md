# 25 SQL Interview Questions Based on This Project

Answers are written the way a fresher can say them aloud in 30-60 seconds, each anchored in a real query from this
repository so you can say *"in my project I did exactly this..."*. Reference codes (B12, AQ05 ...) point to
`queries/`.

---
### Database design

**1. Why did you split the data into 10 tables instead of one big table?**
Normalization (3NF). Each fact is stored once: a customer's city lives only in `Customers`, a product's price only in
`Products`. This avoids update/insert/delete anomalies and saves space. Facts are connected with foreign keys.

**2. Why is `Order_Details` separate from `Orders`?**
One order has many products - a one-to-many relationship. `Orders` holds one row per order (who, where, when);
`Order_Details` holds one row per product line (what, how many, price). Putting lines in the order table would repeat
the customer data or force repeating columns (product1, product2...).

**3. Why doesn't the `Orders` table store the order total?**
It is derivable from the lines (`SUM(line_total)`). Storing it would be redundant and could drift out of sync. I expose
it through the view `vw_order_totals` instead.

**4. Why is `unit_price` stored again in `Order_Details` when `Products` has a price?**
`Products.unit_price` is today's price; `Order_Details.unit_price` is the price *at the time of sale*. Without the
snapshot, a price change would silently rewrite historical revenue.

**5. What constraints did you use and why?**
PRIMARY KEY (identity), FOREIGN KEY (integrity between tables), UNIQUE (email, SKU, one payment per order), NOT NULL
(mandatory fields), CHECK (price > 0, cost < price, discount 0-100, valid status lists, stock >= 0). Constraints
protect the data regardless of which application writes to it.

**6. What is a generated column?**
`line_total` is `GENERATED ALWAYS AS (quantity * unit_price * (1 - discount/100)) STORED`. MySQL calculates it, so it
can never disagree with the inputs. STORED means it is saved on disk and can be indexed.

**7. How did you model the employee hierarchy and category tree?**
Self-referencing foreign keys: `Employees.manager_id → employee_id` and `Categories.parent_category_id →
category_id`. I query them with recursive CTEs (AQ16, AQ17).

### Joins, subqueries, aggregation

**8. INNER vs LEFT JOIN - where did you need LEFT JOIN?**
To find customers who never ordered (IQ02): `LEFT JOIN Orders ... WHERE o.order_id IS NULL`. An INNER JOIN would drop
exactly the customers I was looking for.

**9. WHERE vs HAVING?**
WHERE filters rows before grouping; HAVING filters groups after aggregation. Example BQ09: stores with more than 700
completed orders needs `HAVING COUNT(*) > 700`.

**10. Explain the correlated subquery in IQ08 and how to avoid it.**
"Products priced above their category average" - the inner query refers to the outer row, so it re-runs for each
product. The alternative is `AVG(unit_price) OVER (PARTITION BY category_id)` - one pass (see optimization CASE 5).

**11. EXISTS vs IN vs JOIN?**
EXISTS stops at the first match and is NULL-safe; IN compares to a list and `NOT IN` breaks if the list contains
NULL; JOIN can multiply rows. For "has at least one" questions I use EXISTS (IQ09).

**12. Why `AVG(order_total)` and not `AVG(line_total)` for average order value? (B07)**
`AVG(line_total)` averages product lines and understates basket value. I first sum lines per order (view
`vw_order_totals`) and then average the orders.

**13. How do you avoid "divide by zero" and NULL problems?**
`NULLIF(x, 0)` turns 0 into NULL so division returns NULL instead of an error; `COALESCE` replaces NULL with a
default; and I remember `COUNT(col)` skips NULLs while `COUNT(*)` does not (BQ10, IQ15).

### Window functions and CTEs

**14. What is a window function? How is it different from GROUP BY?**
It calculates over a set of related rows *without collapsing them*. GROUP BY returns one row per group; a window
function keeps every row and adds the calculated column (running total, rank, previous value).

**15. RANK vs DENSE_RANK vs ROW_NUMBER?**
With revenue ties: ROW_NUMBER 1,2,3,4 (always unique); RANK 1,2,2,4 (gap after tie); DENSE_RANK 1,2,2,3 (no gap).
AQ12 shows all three side by side.

**16. How did you calculate month-over-month and year-over-year growth?**
`LAG(revenue)` gives the previous month; `LAG(revenue, 12)` gives the same month last year. Growth % = (current -
previous) / previous × 100, with `NULLIF` to avoid division by zero (AQ02, AQ03).

**17. How did you build a running total and a moving average?**
`SUM(revenue) OVER (ORDER BY month)` for the running total, and `AVG(revenue) OVER (ORDER BY month ROWS BETWEEN 2
PRECEDING AND CURRENT ROW)` for a 3-month moving average (AQ01).

**18. What is a CTE and when is a recursive CTE needed?**
A CTE (`WITH`) is a named temporary result that makes long queries readable. A recursive CTE has an anchor part and a
recursive part and is used for hierarchies of unknown depth - I used it for the org chart, category paths and a
calendar generator (AQ16-AQ18).

**19. Explain your RFM segmentation.**
Recency (days since last order), Frequency (number of orders), Monetary (total spend) are scored 1-5. I used `NTILE(5)`
for recency and monetary and fixed bands for frequency because NTILE splits tied values arbitrarily. Segments such as
Champions or At Risk come from CASE rules (AQ05).

**20. How did you do cohort retention?**
Cohort = month of a customer's first purchase. For every later activity month I compute `TIMESTAMPDIFF(MONTH,
cohort_month, activity_month)` and count active customers; conditional aggregation pivots months 0-6 into columns
(AQ07).

### Programming and transactions

**21. Why does `sp_place_order` use a transaction and an error handler?**
An order is header + lines + payment. If the stock check or an insert fails halfway, half an order would remain.
`START TRANSACTION ... COMMIT`, with `DECLARE EXIT HANDLER FOR SQLEXCEPTION ... ROLLBACK`, makes it all-or-nothing
(Atomicity from ACID). The procedure returns a readable error message instead of crashing.

**22. What triggers did you create and what is a risk of triggers?**
Six: reduce stock after sale, restore stock on cancel, validate returns, block discontinued products, price-change
audit, protect completed orders from deletion. Risks: hidden logic, harder debugging, and performance cost on bulk
loads - which is why `insert_data.sql` runs *before* the triggers are created.

### Performance

**23. How did you improve query performance? Show evidence.**
Used `EXPLAIN ANALYZE` before and after. Examples: an index on `order_date` changed a full table scan of 7,377 rows
(1.31 ms) to a range scan of 443 rows (0.12 ms); a covering index on a 1,006,272-row benchmark table cut a monthly
report from 306 ms to 27 ms (~11× faster); a composite index `(customer_id, order_status, order_date)` removed a
filesort. Also rewrote `YEAR(order_date) = 2025` as a date range so the index can be used (sargable).

**24. Tell me about the trade-offs of indexes and the "leftmost prefix" rule.**
Indexes speed up reads but slow INSERT/UPDATE/DELETE and use disk, so only index columns used in WHERE / JOIN / ORDER
BY. A composite index (a, b, c) can serve filters on a, on a+b, or a+b+c - but not on b alone. Put equality columns
first, range/sort column last.

**25. What are views and why did you create six of them?**
A view is a saved SELECT that behaves like a table. `vw_sales_fact` joins 6 tables once so analysts do not repeat
the joins, and it fixes ONE definition of "revenue" (completed orders only). Views also hide columns for security and
do not store data themselves (they always show current rows).

---
### Bonus: how to explain the project in 60 seconds
"I built a retail BI system in MySQL 8: 10 normalized tables, about 15,700 order lines for 1,250 customers over two
years of synthetic data. I wrote 33 business queries plus advanced analytics - RFM segmentation, cohort retention,
CLV and churn - used window functions and recursive CTEs, added views, stored procedures with transactions, triggers,
and proved index improvements with EXPLAIN ANALYZE. For example, the analysis showed Electronics is 45 % of revenue
but only ~22 % of profit, and dead stock is about 48 % of inventory value."
