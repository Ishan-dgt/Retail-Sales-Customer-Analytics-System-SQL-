#!/usr/bin/env python3
"""
Synthetic data generator - Retail-Business-Intelligence-SQL
-----------------------------------------------------------
Generates a reproducible (fixed random seed) retail dataset and writes:
  * database/insert_data.sql   (multi-row INSERT statements, FK-safe order)
  * dataset/*.csv              (same data as CSV; NULL written as \\N)

Run:  python3 dataset/generate_data.py
Only the Python standard library is needed.

Design notes (what makes the data "realistic"):
  * 2 years of history (2024-01-01 .. 2025-12-31) with business growth in 2025
  * Customer behaviour groups: champion / regular / occasional / one-time /
    lapsed (stopped buying mid-way) / inactive (registered, never bought)
  * Festive-season (Oct-Nov) demand and deeper discounts
  * Per-category return rates (Fashion and Electronics return more)
  * Each store stocks ~90% of the catalogue; orders only contain stocked items
  * Inventory snapshot is derived from real sales velocity, with deliberate
    stock-outs, healthy stock, overstock and dead stock
  * Payment amount always equals the order total (referential + value integrity)
"""
import csv, os, random
from datetime import date, datetime, timedelta
from decimal import Decimal, ROUND_HALF_UP

random.seed(20251231)
START, END = date(2024, 1, 1), date(2025, 12, 31)
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)


# ------------------------------------------------------------------ helpers
def rdate(a, b):
    return a + timedelta(days=random.randint(0, (b - a).days))


def money(qty, price, disc):
    """qty * price * (1 - disc/100) rounded half-up to 2 dp - same as MySQL DECIMAL."""
    v = Decimal(qty) * Decimal(str(price)) * (1 - Decimal(str(disc)) / 100)
    return float(v.quantize(Decimal('0.01'), ROUND_HALF_UP))


def wchoice(items, weights):
    return random.choices(items, weights=weights, k=1)[0]


def sql_val(v):
    if v is None:
        return "NULL"
    if isinstance(v, bool):
        return "1" if v else "0"
    if isinstance(v, (int, float)):
        return repr(v) if isinstance(v, float) else str(v)
    if isinstance(v, datetime):
        return "'" + v.strftime("%Y-%m-%d %H:%M:%S") + "'"
    if isinstance(v, date):
        return "'" + v.strftime("%Y-%m-%d") + "'"
    return "'" + str(v).replace("\\", "\\\\").replace("'", "''") + "'"


def csv_val(v):
    if v is None:
        return "\\N"
    if isinstance(v, datetime):
        return v.strftime("%Y-%m-%d %H:%M:%S")
    return v


# ------------------------------------------------------------------ names
M_FIRST = ["Aarav", "Vihaan", "Arjun", "Reyansh", "Ishaan", "Rohan", "Kabir", "Aditya", "Rahul", "Siddharth", "Amit", "Sourav", "Debashis", "Rajesh", "Karthik", "Manoj", "Nikhil", "Pranav", "Suresh", "Vikram", "Anirban", "Subham", "Harsh", "Yash", "Tanmay"]
F_FIRST = ["Ananya", "Diya", "Aadhya", "Saanvi", "Ishita", "Priya", "Neha", "Pooja", "Sneha", "Riya", "Meera", "Kavya", "Shreya", "Anjali", "Debjani", "Sunita", "Lakshmi", "Nandini", "Tanvi", "Aditi", "Sayani", "Rituparna", "Swati", "Pallavi", "Madhuri"]
LAST = ["Sharma", "Verma", "Gupta", "Singh", "Patel", "Das", "Banerjee", "Chatterjee", "Mukherjee", "Ghosh", "Roy", "Sen", "Iyer", "Nair", "Reddy", "Rao", "Kumar", "Mehta", "Shah", "Joshi", "Kulkarni", "Desai", "Bose", "Dutta", "Pillai", "Chowdhury", "Mishra", "Agarwal", "Jain", "Yadav"]

# ------------------------------------------------------------------ stores
# name, city, state, region, opening_date, sqft, customer-city weight
STORE_DEF = [
    ("Kolkata Salt Lake", "Kolkata", "West Bengal", "East", "2019-03-15", 14000, 12),
    ("Mumbai Andheri", "Mumbai", "Maharashtra", "West", "2018-06-01", 18000, 14),
    ("Delhi Connaught Place", "Delhi", "Delhi", "North", "2018-01-20", 17000, 14),
    ("Bengaluru Indiranagar", "Bengaluru", "Karnataka", "South", "2019-09-10", 16000, 13),
    ("Chennai T Nagar", "Chennai", "Tamil Nadu", "South", "2020-02-14", 13000, 9),
    ("Hyderabad Banjara Hills", "Hyderabad", "Telangana", "South", "2020-11-05", 13500, 9),
    ("Pune Koregaon Park", "Pune", "Maharashtra", "West", "2021-04-18", 11000, 8),
    ("Ahmedabad CG Road", "Ahmedabad", "Gujarat", "West", "2021-10-02", 10500, 6),
    ("Jaipur MI Road", "Jaipur", "Rajasthan", "North", "2022-03-12", 9500, 5),
    ("Lucknow Hazratganj", "Lucknow", "Uttar Pradesh", "North", "2022-08-25", 9000, 4),
    ("Bhubaneswar Saheed Nagar", "Bhubaneswar", "Odisha", "East", "2023-01-30", 8000, 3),
    ("Guwahati GS Road", "Guwahati", "Assam", "East", "2023-08-21", 7500, 3),
]
REGIONS = ["North", "South", "East", "West"]

# ------------------------------------------------------------------ catalogue
# parent -> (margin range, return rate, brands, {sub: [(product, price INR)]})
CATALOG = {
    "Electronics": ((0.10, 0.22), 0.08, ["Zenix", "Aurora", "Vertex", "Pixelon"], {
        "Mobiles": [("5G Smartphone 128GB", 18999), ("5G Smartphone 256GB", 27999), ("Budget Smartphone 64GB", 8999), ("Flagship Smartphone 512GB", 64999), ("Foldable Smartphone", 89999)],
        "Laptops": [("14in Everyday Laptop i5", 52999), ("15.6in Gaming Laptop", 84999), ("13in Ultrabook", 74999), ("14in Student Laptop", 34999), ("2-in-1 Convertible Laptop", 61999)],
        "Audio": [("Wireless Earbuds", 1499), ("Over-Ear Headphones", 2999), ("Bluetooth Speaker", 1999), ("Soundbar 2.1", 6999), ("Neckband Earphones", 899)],
        "Electronics Accessories": [("65W Fast Charger", 1299), ("Power Bank 20000mAh", 1799), ("USB-C Cable 3-Pack", 499), ("Wireless Mouse", 799), ("Laptop Backpack", 2199)]}),
    "Fashion": ((0.35, 0.55), 0.12, ["UrbanLoom", "Kaveri Weaves", "StrideCo", "Thread & Co"], {
        "Mens Wear": [("Cotton Casual Shirt", 1299), ("Slim Fit Jeans", 1999), ("Formal Trousers", 1799), ("Polo T-Shirt", 799), ("Winter Jacket", 3499)],
        "Womens Wear": [("Cotton Kurti", 999), ("Printed Saree", 2499), ("Palazzo Set", 1499), ("Denim Jacket", 2299), ("Anarkali Suit", 3299)],
        "Footwear": [("Running Shoes", 2999), ("Leather Formal Shoes", 3499), ("Casual Sneakers", 2499), ("Open Sandals", 899), ("Slip-on Loafers", 1999)],
        "Fashion Accessories": [("Leather Wallet", 899), ("Analog Watch", 2999), ("Sunglasses", 1599), ("Leather Belt", 699), ("Handbag", 2799)]}),
    "Home & Kitchen": ((0.25, 0.40), 0.05, ["HomeNest", "KitchenKraft", "Casa Verde"], {
        "Cookware": [("Non-Stick Fry Pan", 1099), ("3L Pressure Cooker", 1899), ("Steel Pot Set", 2799), ("Cast Iron Tawa", 1299), ("Glass Lunch Box Set", 899)],
        "Kitchen Appliances": [("Mixer Grinder", 3499), ("Air Fryer", 5999), ("Electric Kettle", 1299), ("Induction Cooktop", 2499), ("20L Microwave Oven", 7999)],
        "Furniture": [("Study Table", 4999), ("Ergonomic Office Chair", 7499), ("5-Tier Bookshelf", 3999), ("Shoe Rack", 1999), ("Bedside Table", 2499)],
        "Home Decor": [("LED String Lights", 599), ("Wall Clock", 1299), ("Cushion Cover Set", 799), ("Table Lamp", 1499), ("Wall Art Frame Set", 1999)]}),
    "Grocery": ((0.12, 0.25), 0.015, ["FreshHarvest", "Annapurna Foods", "GoldenGrain"], {
        "Staples": [("Basmati Rice 5kg", 649), ("Whole Wheat Atta 10kg", 499), ("Toor Dal 1kg", 169), ("Mustard Oil 1L", 189), ("Sugar 5kg", 245)],
        "Snacks & Beverages": [("Masala Tea 500g", 299), ("Instant Coffee 200g", 449), ("Assorted Biscuits Pack", 120), ("Namkeen Mix 1kg", 280), ("Dark Chocolate Box", 399)],
        "Packaged Foods": [("Instant Noodles 12-Pack", 168), ("Pasta 500g", 99), ("Ready-to-Eat Meal Kit", 249), ("Peanut Butter 1kg", 349), ("Cornflakes 1kg", 389)],
        "Health Foods": [("Rolled Oats 1kg", 199), ("Mixed Dry Fruits 500g", 699), ("Protein Bars Box of 12", 899), ("Green Tea 100 Bags", 349), ("Natural Honey 1kg", 449)]}),
    "Beauty & Personal Care": ((0.40, 0.60), 0.04, ["GlowLab", "Veda Botanics", "PureBloom"], {
        "Skincare": [("Vitamin C Serum", 799), ("SPF 50 Sunscreen", 499), ("Daily Moisturizer", 350), ("Gentle Face Wash", 249), ("Night Repair Cream", 699)],
        "Haircare": [("Argan Shampoo", 449), ("Hair Oil 1L", 399), ("Deep Conditioner", 399), ("Hair Serum", 599), ("Ionic Hair Dryer", 1799)],
        "Makeup": [("Matte Lipstick", 599), ("Compact Powder", 399), ("Kajal Pack of 3", 299), ("Liquid Foundation", 799), ("Eyeshadow Palette", 999)],
        "Fragrance & Grooming": [("Eau de Parfum 100ml", 1499), ("Deodorant Pack of 3", 399), ("Beard Trimmer", 1599), ("Aftershave Lotion", 449), ("Body Mist", 349)]}),
    "Sports & Fitness": ((0.25, 0.45), 0.06, ["FitForge", "TrailPeak", "ProStrike"], {
        "Fitness Equipment": [("Yoga Mat", 799), ("Adjustable Dumbbell Set", 3999), ("Resistance Bands Set", 699), ("Skipping Rope", 299), ("Foam Roller", 899)],
        "Outdoor & Camping": [("2-Person Tent", 3499), ("50L Trekking Backpack", 3299), ("Steel Water Bottle 1L", 599), ("Camping Lantern", 899), ("Sleeping Bag", 2299)],
        "Team Sports": [("Cricket Bat", 2499), ("Football Size 5", 899), ("Badminton Racket Pair", 1799), ("Basketball", 1099), ("Cricket Ball Set", 699)],
        "Sportswear": [("Dri-Fit T-Shirt", 699), ("Track Pants", 999), ("Compression Tights", 1199), ("Sports Bra", 799), ("Gym Shorts", 599)]}),
}
RETURN_REASONS = {
    "Electronics": (["Defective Product", "Not as Described", "Changed Mind", "Damaged in Transit"], [45, 20, 20, 15]),
    "Fashion": (["Size/Fit Issue", "Changed Mind", "Not as Described", "Defective Product"], [50, 25, 15, 10]),
    "default": (["Defective Product", "Changed Mind", "Not as Described", "Wrong Item Delivered", "Damaged in Transit"], [25, 30, 20, 15, 10]),
}

# ================================================================== BUILD
# --- categories (parents first, then sub-categories that point to parents)
categories, cat_id = [], {}
for parent in CATALOG:
    cid = len(categories) + 1
    cat_id[parent] = cid
    categories.append((cid, parent, None))
for parent, (_, _, _, subs) in CATALOG.items():
    for sub in subs:
        cid = len(categories) + 1
        cat_id[sub] = cid
        categories.append((cid, sub, cat_id[parent]))

# --- products
products, prod_meta = [], {}
for parent, (mrange, rrate, brands, subs) in CATALOG.items():
    for sub, items in subs.items():
        for base, price in items:
            pid = len(products) + 1
            brand = random.choice(brands)
            margin = random.uniform(*mrange)
            cost = round(price * (1 - margin), 2)
            if random.random() < 0.9:
                launch = date(2023, 1, 1) + timedelta(days=random.randint(0, 700))
            else:
                launch = rdate(date(2024, 3, 1), date(2025, 6, 30))
            sku = f"SKU-{parent[:3].upper()}-{pid:04d}"
            products.append([pid, sku, f"{brand} {base}", cat_id[sub], brand, float(price), cost, launch, 1])
            prod_meta[pid] = dict(parent=parent, price=float(price), launch=launch, rrate=rrate)
# popularity weights: log-normal, cheaper items sell more, a few deliberate laggards
for pid, m in prod_meta.items():
    w = random.lognormvariate(0, 0.9) / (((m["price"] / 1000.0) ** 0.65) if m["price"] > 1000 else 1.0)
    if m["parent"] == "Grocery":
        w *= 1.6
    m["w"] = w
for pid in random.sample(list(prod_meta), 14):
    prod_meta[pid]["w"] *= 0.06           # underperformers
for pid in random.sample(list(prod_meta), 3):
    prod_meta[pid]["w"] *= 0.005          # near-dead products
for pid in random.sample([p for p in prod_meta if prod_meta[p]["w"] > 0.3], 3):
    products[pid - 1][8] = 0              # discontinued (is_active = 0)
products = [tuple(p) for p in products]

# --- stores
stores = []
for i, (n, c, s, r, od, sq, _) in enumerate(STORE_DEF, 1):
    stores.append((i, n, c, s, r, date.fromisoformat(od), sq))

# --- employees (hierarchy: Director -> Regional Manager -> Store Manager -> Sales Associate)
employees = []


def new_emp(title, store_id, mgr, hire, salary):
    eid = len(employees) + 1
    g = random.choice("MF")
    fn = random.choice(M_FIRST if g == "M" else F_FIRST)
    ln = random.choice(LAST)
    employees.append((eid, fn, ln, f"{fn.lower()}.{ln.lower()}{eid}@retailco.example", title, store_id, mgr, hire, salary))
    return eid


director = new_emp("Director - Retail Operations", None, None, date(2018, 1, 5), 4200000.00)
reg_mgr = {r: new_emp("Regional Manager", None, director, rdate(date(2018, 6, 1), date(2020, 6, 1)), 1800000.00) for r in REGIONS}
store_assoc = {}
for (sid, n, c, s, r, od, sq) in stores:
    sm = new_emp("Store Manager", sid, reg_mgr[r], od - timedelta(days=30), round(random.uniform(720000, 980000), 2))
    store_assoc[sid] = []
    for _ in range(5):
        if random.random() < 0.85:
            hire = rdate(date(2021, 1, 1), date(2023, 12, 31))
        else:
            hire = rdate(date(2024, 6, 1), date(2025, 6, 30))
        hire = max(hire, od)
        title = "Sales Associate" if random.random() < 0.8 else "Senior Sales Associate"
        e = new_emp(title, sid, sm, hire, round(random.uniform(240000, 420000), 2))
        store_assoc[sid].append((e, hire))
    store_assoc[sid].append((sm, od))

# --- customers
city_w = [d[6] for d in STORE_DEF]
customers, seg = [], {}
SEGS = ["champion", "regular", "occasional", "one_time", "lapsed", "inactive"]
SEG_W = [8, 27, 32, 20, 10, 3]
N_CUST = 1250
for cid in range(1, N_CUST + 1):
    gender = wchoice(["M", "F", "O"], [48, 50, 2])
    fn = random.choice(M_FIRST if gender == "M" else F_FIRST if gender == "F" else M_FIRST + F_FIRST)
    ln = random.choice(LAST)
    store = random.choices(stores, weights=city_w)[0]
    if random.random() < 0.30:
        reg = rdate(date(2023, 3, 1), date(2023, 12, 31))
    else:
        reg = date(2024, 1, 1) + timedelta(days=int(random.triangular(0, 700, 690)))
    reg = min(reg, date(2025, 12, 15))
    phone = None if random.random() < 0.05 else f"{random.choice('6789')}{random.randint(10**8, 10**9 - 1)}"
    dob = None if random.random() < 0.08 else rdate(date(1958, 1, 1), date(2005, 1, 1))
    chan = wchoice(["Organic", "Referral", "Social Media", "Email Campaign", "Walk-in"], [35, 20, 20, 15, 10])
    customers.append((cid, fn, ln, f"{fn.lower()}.{ln.lower()}{cid}@example.com", phone, gender, dob, store[2], store[3], reg, chan))
    seg[cid] = wchoice(SEGS, SEG_W)
cust_store = {c[0]: next(s[0] for s in stores if s[2] == c[7]) for c in customers}

# --- order skeletons per customer (date, customer_id)
MEAN_GAP = {"champion": 20, "regular": 50, "occasional": 115, "lapsed": 45}
raw_orders = []
for c in customers:
    cid, reg, sg = c[0], c[9], seg[c[0]]
    if sg == "inactive":
        continue
    first = reg + timedelta(days=random.randint(0, 25))
    if first < START:      # existing customer: mid-cycle when our 2-year window opens
        first = START + timedelta(days=min(200, int(random.expovariate(1.0 / MEAN_GAP.get(sg, 120)))))
    if first > END:
        continue
    dates = [first]
    if sg != "one_time":
        cutoff = END
        if sg == "lapsed":
            cutoff = max(first + timedelta(days=45), rdate(date(2024, 7, 1), date(2025, 7, 31)))
        cur = first
        while len(dates) < 40:
            cur = cur + timedelta(days=3 + int(random.expovariate(1.0 / MEAN_GAP[sg])))
            if cur > min(cutoff, END):
                break
            dates.append(cur)
        for yr in (2024, 2025):                      # festive-season extra order
            fs = rdate(date(yr, 10, 10), date(yr, 11, 15))
            if first < fs <= min(cutoff, END) and random.random() < 0.35:
                dates.append(fs)
    for d in sorted(set(dates)):
        raw_orders.append((d, cid))
raw_orders.sort()

# --- store assortment (each store stocks ~90% of the catalogue)
assort = {}
for s in stores:
    pool = [p[0] for p in products if random.random() < 0.9]
    assort[s[0]] = (pool, [prod_meta[p]["w"] for p in pool])


def pick_products(sid, d, k):
    pool, wts = assort[sid]
    chosen = []
    for p in random.choices(pool, weights=wts, k=k * 6):
        if prod_meta[p]["launch"] <= d and products[p - 1][8] == 1 and p not in chosen:
            chosen.append(p)
        if len(chosen) == k:
            break
    return chosen


# --- orders, order details, payments, returns
orders, details, payments, returns_ = [], [], [], []
for oid, (d, cid) in enumerate(raw_orders, 1):
    sid = cust_store[cid] if random.random() < 0.82 else random.choice(stores)[0]
    ts = datetime(d.year, d.month, d.day, random.randint(10, 21), random.randint(0, 59), random.randint(0, 59))
    channel = "Online" if random.random() < (0.30 if d.year == 2024 else 0.40) else "In-Store"
    r = random.random()
    status = "Completed"
    if d >= date(2025, 12, 29) and r < 0.45:
        status = "Pending"
    elif r < 0.04:
        status = "Cancelled"
    eligible = [e for e, h in store_assoc[sid] if h <= d] or [store_assoc[sid][-1][0]]
    emp = random.choice(eligible)
    orders.append((oid, cid, sid, emp, ts, status, channel))
    k = wchoice([1, 2, 3, 4, 5], [38, 30, 18, 9, 5])
    festive = d.month in (10, 11)
    total = 0.0
    pids = pick_products(sid, d, k)
    tries = 0
    while not pids and tries < 20:                   # rare: nothing eligible on first draw
        pids = pick_products(sid, d, 1)
        tries += 1
    if not pids:                                     # fall back to ANY eligible product the store stocks
        pids = [next(p for p in assort[sid][0] if prod_meta[p]["launch"] <= d and products[p - 1][8] == 1)]
    for pid in pids:
        m = prod_meta[pid]
        if m["parent"] == "Grocery":
            qty = wchoice([1, 2, 3, 4, 5], [45, 25, 15, 10, 5])
        else:
            qty = 1 if m["price"] > 15000 else wchoice([1, 2, 3], [80, 15, 5])
        up = round(m["price"] * (0.95 if d.year == 2024 else 1.0), 2)
        disc = wchoice([0, 5, 10, 15, 20], [35, 15, 25, 15, 10] if festive else [60, 15, 12, 8, 5])
        odid = len(details) + 1
        details.append((odid, oid, pid, qty, up, float(disc)))
        total += money(qty, up, disc)
        if status == "Completed" and random.random() < m["rrate"]:
            rd = d + timedelta(days=random.randint(2, 25))
            if rd <= END:
                rq = random.randint(1, qty)
                reasons, rw = RETURN_REASONS.get(m["parent"], RETURN_REASONS["default"])
                if rd <= END - timedelta(days=7):
                    rs = wchoice(["Approved", "Rejected", "Pending"], [88, 8, 4])
                else:
                    rs = wchoice(["Approved", "Pending", "Rejected"], [30, 60, 10])
                returns_.append((len(returns_) + 1, odid, rd, rq, wchoice(reasons, rw), money(rq, up, disc), rs))
    if channel == "Online":
        method = wchoice(["UPI", "Credit Card", "Debit Card", "Net Banking", "Wallet"], [45, 25, 15, 10, 5])
    else:
        method = wchoice(["UPI", "Credit Card", "Debit Card", "Cash", "Wallet"], [38, 20, 20, 17, 5])
    pstatus = {"Completed": "Completed", "Pending": "Pending"}.get(status) or wchoice(["Refunded", "Failed"], [60, 40])
    payments.append((oid, oid, ts + timedelta(minutes=random.randint(1, 20)), method, round(total, 2), pstatus))

# --- inventory snapshot as of END derived from the last 180 days of sales velocity
cut180 = datetime(2025, 7, 5)          # orders on/after this moment = "last 180 days"
vel = {}
ord_by_id = {o[0]: o for o in orders}
for (odid, oid, pid, qty, up, disc) in details:
    o = ord_by_id[oid]
    if o[4] >= cut180 and o[5] != "Cancelled":
        vel[(o[2], pid)] = vel.get((o[2], pid), 0) + qty
inventory = []
for s_ in stores:
    pool, _ = assort[s_[0]]
    for pid in pool:
        v = vel.get((s_[0], pid), 0) / 180.0
        price = prod_meta[pid]["price"]
        # shelf-minimum depends on ticket size: nobody keeps 30 laptops of a slow model
        floor_u = 3 if price < 3000 else (2 if price < 15000 else 1)
        if v == 0:                                   # no sale in 180 days -> dead stock
            reorder, mx = floor_u, floor_u * 4
            qty_oh = random.randint(floor_u, floor_u * 5) if price < 15000 else random.randint(1, 3)
            restock = rdate(date(2025, 2, 1), date(2025, 6, 30))
        else:
            reorder = max(floor_u, int(-(-v * 21 // 1)))     # ~3 weeks of demand (ceil)
            mx = max(reorder * 3, int(-(-v * 90 // 1)) + floor_u * 2)
            kind = wchoice(["low", "normal", "over"], [14, 66, 20])
            if kind == "low":
                qty_oh = 0 if random.random() < 0.35 else random.randint(1, reorder)
                restock = rdate(date(2025, 9, 1), date(2025, 11, 30))
            elif kind == "normal":
                qty_oh = random.randint(reorder + 1, mx)
                restock = rdate(date(2025, 11, 1), date(2025, 12, 28))
            else:
                qty_oh = random.randint(mx + 1, mx * 3)
                restock = rdate(date(2025, 6, 1), date(2025, 10, 15))
        inventory.append((len(inventory) + 1, s_[0], pid, qty_oh, reorder, mx, restock))

# ================================================================== WRITE
TABLES = [
    ("Categories", ["category_id", "category_name", "parent_category_id"], categories),
    ("Products", ["product_id", "sku", "product_name", "category_id", "brand", "unit_price", "cost_price", "launch_date", "is_active"], products),
    ("Stores", ["store_id", "store_name", "city", "state", "region", "opening_date", "store_size_sqft"], stores),
    ("Employees", ["employee_id", "first_name", "last_name", "email", "job_title", "store_id", "manager_id", "hire_date", "salary"], employees),
    ("Customers", ["customer_id", "first_name", "last_name", "email", "phone", "gender", "date_of_birth", "city", "state", "registration_date", "acquisition_channel"], customers),
    ("Orders", ["order_id", "customer_id", "store_id", "employee_id", "order_date", "order_status", "sales_channel"], orders),
    ("Order_Details", ["order_detail_id", "order_id", "product_id", "quantity", "unit_price", "discount_pct"], details),
    ("Payments", ["payment_id", "order_id", "payment_date", "payment_method", "amount", "payment_status"], payments),
    ("Inventory", ["inventory_id", "store_id", "product_id", "quantity_on_hand", "reorder_level", "max_stock_level", "last_restock_date"], inventory),
    ("Returns", ["return_id", "order_detail_id", "return_date", "quantity_returned", "return_reason", "refund_amount", "return_status"], returns_),
]
os.makedirs(os.path.join(ROOT, "database"), exist_ok=True)
with open(os.path.join(ROOT, "database", "insert_data.sql"), "w", encoding="utf-8") as f:
    f.write("-- ============================================================\n"
            "-- insert_data.sql  (auto-generated by dataset/generate_data.py)\n"
            "-- Run AFTER create_tables.sql. Triggers must NOT exist yet\n"
            "-- (they would fire during this bulk load).\n"
            "-- ============================================================\n"
            "USE retail_bi;\nSET FOREIGN_KEY_CHECKS = 0;\nSET UNIQUE_CHECKS = 0;\n\n")
    for name, cols, rows in TABLES:
        f.write(f"-- {name}: {len(rows)} rows\n")
        for i in range(0, len(rows), 500):
            chunk = rows[i:i + 500]
            f.write(f"INSERT INTO {name} ({', '.join(cols)}) VALUES\n")
            f.write(",\n".join("(" + ", ".join(sql_val(v) for v in r) + ")" for r in chunk) + ";\n")
        f.write("\n")
    f.write("SET UNIQUE_CHECKS = 1;\nSET FOREIGN_KEY_CHECKS = 1;\n\n"
            "-- Sanity check: row counts per table\n"
            "SELECT 'Customers' AS table_name, COUNT(*) AS row_count FROM Customers\n"
            "UNION ALL SELECT 'Products', COUNT(*) FROM Products\n"
            "UNION ALL SELECT 'Categories', COUNT(*) FROM Categories\n"
            "UNION ALL SELECT 'Stores', COUNT(*) FROM Stores\n"
            "UNION ALL SELECT 'Employees', COUNT(*) FROM Employees\n"
            "UNION ALL SELECT 'Orders', COUNT(*) FROM Orders\n"
            "UNION ALL SELECT 'Order_Details', COUNT(*) FROM Order_Details\n"
            "UNION ALL SELECT 'Payments', COUNT(*) FROM Payments\n"
            "UNION ALL SELECT 'Inventory', COUNT(*) FROM Inventory\n"
            "UNION ALL SELECT 'Returns', COUNT(*) FROM Returns;\n")
for name, cols, rows in TABLES:
    with open(os.path.join(HERE, f"{name.lower()}.csv"), "w", newline="", encoding="utf-8") as cf:
        w = csv.writer(cf, lineterminator="\n")
        w.writerow(cols)
        for r in rows:
            w.writerow([csv_val(v) for v in r])
print({n: len(r) for n, _, r in TABLES})
