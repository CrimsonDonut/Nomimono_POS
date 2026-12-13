<?php
// Order queue and status updates. Cashiers can only view.
require __DIR__ . '/../../config/auth.php';

serve(['kitchen', 'cashier', 'owner'], [
    'low_stock' => function (PDO $pdo) {
        if ($_SESSION['user']['role'] === 'cashier') respond('Not allowed', 403);
        return run($pdo, 'SELECT * FROM fn_low_stock()');
    },
    'queue'  => ['SELECT * FROM fn_kitchen_queue()'],
    'order'  => ['SELECT * FROM fn_order_details(?)', ['order_id']],
    'status' => function (PDO $pdo, array $in) {
        require_post();
        if ($_SESSION['user']['role'] === 'cashier') respond('Only kitchen staff can update orders', 403);
        return run($pdo, 'CALL sp_update_order_status(?,?,?)', args(['order_id', 'status', '@uid'], $in));
    },
]);
