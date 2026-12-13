<?php require __DIR__ . '/../config/auth.php';
require_page('cashier', 'owner'); ?>
<!doctype html>
<html lang="en">
<title>NOMI POS</title>
<?php require_once __DIR__ . '/head.php'; ?>

<body class="app pos"><?php require __DIR__ . '/../config/rail.php';
                        rail('point_of_sale', 'POS · NOMIMONO', '<button id="voidBtn">Void order</button><button id="receiptBtn">Receipts</button><button id="cashBtn">Cash report</button>'); ?>
    <main>
        <section>
            <nav id="cats" class="pills"></nav>
            <div id="menu" class="grid"></div>
        </section>
        <aside>
            <h2>New order</h2>
            <div id="type" class="seg"><button data-v="dine_in">Dine-in</button><button data-v="takeout">Takeaway</button><button id="clear">Clear</button></div>
            <ul id="cart"></ul><select id="disc" aria-label="Discount"></select>
            <p class="total">Total <b id="total"></b></p>
            <div id="method" class="seg"><button data-v="cash">Cash</button><button data-v="ewallet">E-wallet</button><button data-v="card">Card</button></div>
            <input id="paid" type="number" min="0" step="0.01" placeholder="Amount tendered"><input id="ref" placeholder="  eference number" hidden>
            <small id="change"></small><button id="pay" class="primary">Pay</button>
        </aside>
    </main>
    <dialog id="dlg"></dialog>
    <script src="assets/app.js"></script>
    <script src="assets/pos.js"></script>
</body>

</html>