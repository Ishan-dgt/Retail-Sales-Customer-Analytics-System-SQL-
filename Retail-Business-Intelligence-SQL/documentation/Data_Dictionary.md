# Data Dictionary

All amounts are in INR. Data window: 2024-01-01 → 2025-12-31 (synthetic). "UQ" = UNIQUE.

| Table | Rows | Grain (one row per...) | Key columns |
|---|---|---|---|
| Categories | 30 | category (6 parents + 24 sub-categories) | `category_id` PK, `parent_category_id` self-FK |
| Products | 120 | product | `product_id` PK, `sku` UQ, `category_id` FK, `unit_price`, `cost_price`, `is_active` |
| Stores | 12 | store | `store_id` PK, `region` ∈ North/South/East/West |
| Employees | 77 | employee | `employee_id` PK, `store_id` FK (NULL = corporate), `manager_id` self-FK |
| Customers | 1,250 | customer | `customer_id` PK, `email` UQ, `phone`/`date_of_birth` nullable |
| Orders | 7,377 | order header | `customer_id`, `store_id`, `employee_id` FKs; `order_status` ∈ Completed/Cancelled/Pending; `sales_channel` ∈ In-Store/Online |
| Order_Details | 15,723 | order line | `order_id`+`product_id` UQ; `line_total` generated |
| Payments | 7,377 | payment (1 per order) | `order_id` UQ; method ∈ UPI/Credit Card/Debit Card/Cash/Net Banking/Wallet |
| Inventory | 1,299 | store × product stock snapshot (as of 2025-12-31) | `store_id`+`product_id` UQ |
| Returns | 698 | return of an order line | `order_detail_id` FK; status ∈ Approved/Rejected/Pending |

Extra objects: views (`vw_order_totals`, `vw_sales_fact`, `vw_customer_360`, `vw_product_performance`,
`vw_inventory_status`, `vw_monthly_revenue`), tables created by scripts (`Product_Price_Audit`, `Customer_Segments`).

## Business definitions
* **Revenue** = Σ `line_total` for orders with status *Completed*. Cancelled and Pending orders are excluded.
* **Net revenue** = Revenue − Σ approved refunds.
* **Profit** = line_total − quantity × `cost_price` (gross margin; no overheads).
* **As-of date** = latest order date in the data (2025-12-31); queries never use `CURDATE()`.
* **Dead stock** = stock on hand with no sale in the last 180 days. **Overstock** = on hand > `max_stock_level`.

## How the synthetic data was made (`dataset/generate_data.py`, seed 20251231)
Customers belong to behaviour groups (champion, regular, occasional, one-time, lapsed, inactive) that drive how often
and how long they buy; festive Oct-Nov demand and deeper discounts; category-specific return rates; each store stocks
~90 % of the catalogue; payment amount always equals the order total; inventory is derived from recent sales velocity.
Integrity checks (all returned 0 violations): payment = order total, order ≥ registration date, return qty ≤ sold qty,
return ≥ order date, no order without lines, no sale before product launch, only stocked items sold, employee hired
before the order, returns only on completed orders.
