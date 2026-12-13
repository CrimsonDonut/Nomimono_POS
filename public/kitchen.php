<?php require __DIR__ . '/../config/auth.php';
require_page('kitchen', 'cashier', 'owner'); ?>
<!doctype html>
<html lang="en">

<title>NOMI kitchen</title>
<?php require_once __DIR__ . '/head.php'; ?>

<body class="app" data-role="<?= htmlspecialchars($_SESSION['user']['role']) ?>"><?php require __DIR__ . '/../config/rail.php';
                                                                                    rail('receipt_long', 'Store operations / Kitchen queue', '<span id="low" role="status"></span>'); ?>
    <main>
        <div>
            <h1>Kitchen order queue</h1><small>Live dine-in and takeaway tickets from the register.</small>
        </div>
        <nav id="tabs2" class="pills"></nav>
        <div id="orders" class="grid"></div>
    </main>
    <script src="assets/app.js"></script>
    <script src="assets/kitchen.js"></script>
</body>

</html>