-- Run last, on a fresh database. Passwords: owner1234, cashier1234, kitchen1234.
INSERT INTO users (full_name, username, password_hash, role)
SELECT initcap(r), r, crypt(r || '1234', gen_salt('bf')), r FROM unnest(ARRAY['owner','cashier','kitchen']) r;

INSERT INTO categories (category_name) VALUES ('Drinks'), ('Food');
INSERT INTO ingredients (ingredient_name, unit, stock_qty, reorder_level, cost_per_unit) VALUES
 ('Coffee beans','g',5000,500,0.8), ('Milk','ml',20000,1000,0.09), ('Rice','g',40000,2000,0.06), ('Chicken','g',20000,1000,0.22);
INSERT INTO menu_items (category_id, item_name, price) VALUES
 (1,'Latte',120), (1,'Americano',90), (2,'Chicken Rice Bowl',150), (2,'Plain Rice',25);
INSERT INTO recipes VALUES (1,1,18), (1,2,200), (2,1,18), (3,3,200), (3,4,150), (4,3,150);
INSERT INTO addons (category_id, addon_name, price, ingredient_id, qty_used) VALUES
 (1,'Extra shot',30,1,18), (2,'Extra rice',25,3,150);
INSERT INTO discounts (discount_name, discount_type, discount_value, created_by) VALUES
 ('Senior','percent',20,1), ('PWD','percent',20,1);

-- SAMPLE SALES for testing the dashboard. Delete this part for the client's real database.
INSERT INTO orders (client_uuid, user_id, order_type, status, created_at)
SELECT gen_random_uuid(), 2, CASE WHEN g % 3 = 0 THEN 'takeout' ELSE 'dine_in' END, 'completed',
       now() - g * interval '3 hours' FROM generate_series(1, 200) g;
INSERT INTO order_items (order_id, item_id, quantity, unit_price)
SELECT o.order_id, m.item_id, 1 + o.order_id % 3, m.price
FROM orders o JOIN menu_items m ON m.item_id = 1 + o.order_id % 4;
INSERT INTO payments (order_id, method, amount_paid, paid_at)
SELECT order_id, 'cash', total_amount, created_at FROM orders;
