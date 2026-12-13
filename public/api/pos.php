<?php
// Cashier: menu, orders, payments, offline sync, voiding, cash report.
require __DIR__ . '/../../config/auth.php';

serve(['cashier', 'owner'], [
    'categories' => ['SELECT * FROM fn_list_categories()'],
    'menu'       => ['SELECT * FROM fn_get_menu(?)', ['category_id?']],
    'search'     => ['SELECT * FROM fn_search_menu(?)', ['q']],
    'addons'     => ['SELECT * FROM fn_get_addons(?)', ['item_id']],
    'discounts'  => ['SELECT * FROM fn_get_discounts()'],
    'low_stock'  => ['SELECT * FROM fn_low_stock()'],
    'preview'    => ['SELECT * FROM fn_preview_order(?, ?)', ['items', 'discount_id?']],
    'create'     => ['CALL sp_create_order(?,?,?,?,?,?,?,?,false,NULL,NULL,NULL,0)',
        ['@uid', 'order_type', 'discount_id?', 'items', 'payment_method', 'amount_paid', 'provider_ref?', 'client_uuid']],
    'orders'     => ['SELECT * FROM fn_search_orders(?,?,?,?,COALESCE(?::int,50))',
        ['order_no?', 'status?', 'from?', 'to?', 'limit?']],
    'order'      => function (PDO $pdo, array $in) {   // receipt data
        $id = args(['order_id'], $in);
        return ['summary' => run($pdo, 'SELECT * FROM fn_order_summary(?)', $id)[0] ?? null,
                'items'   => run($pdo, 'SELECT * FROM fn_order_details(?)', $id)];
    },
    'void'       => ['CALL sp_void_order(?,?,?)', ['order_id', '@uid', 'reason']],
    'sync'       => function (PDO $pdo, array $in) {   // one result per offline order
        require_post();
        $results = [];
        foreach ((array) ($in['orders'] ?? []) as $o) {
            $uuid = $o['client_uuid'] ?? null;
            try {
                if (!$uuid) { $results[] = ['client_uuid' => null, 'ok' => false, 'error' => 'Missing client_uuid']; continue; }
                $row = run($pdo, "CALL sp_create_order(?,?,?,?,'cash',?,NULL,?,true,?,?,NULL,0)", [
                    $_SESSION['user']['user_id'], $o['order_type'] ?? null, $o['discount_id'] ?? null,
                    $o['items'] ?? [], $o['amount_paid'] ?? null, $uuid,
                    $o['created_at'] ?? null, $o['order_no'] ?? null])[0];
                $results[] = ['client_uuid' => $uuid, 'ok' => true] + $row;
            } catch (PDOException $e) {
                error_log((string) $e);
                $results[] = ['client_uuid' => $uuid, 'ok' => false, 'error' => db_message($e) ?? 'Server error'];
            }
        }
        return $results;
    },
    'cash_expected' => ['SELECT fn_cash_expected(?, COALESCE(?::date, CURRENT_DATE)) AS expected_cash', ['@uid', 'date?']],
    'cash_report'   => ['CALL sp_create_cash_report(?, COALESCE(?::date, CURRENT_DATE), ?, NULL)', ['@uid', 'date?', 'actual_cash']],
]);
