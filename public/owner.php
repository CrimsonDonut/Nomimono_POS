<?php require __DIR__ . '/../config/auth.php';
require_page('owner'); ?>
<!doctype html>
<html lang="en">
<title>NOMI owner</title>
<?php require_once __DIR__ . '/head.php'; ?>

<body class="app"><?php require __DIR__ . '/../config/rail.php';
                    rail('dashboard', 'Store operations'); ?>
    <nav id="tabs" class="pills"></nav>
    <div id="filters"><label>From<input type="date" id="from"></label><label>To<input type="date" id="to"></label></div>
    <div id="view"></div>
    <dialog id="dlg"></dialog>
    <script src="assets/app.js"></script>
    <script src="assets/owner.js"></script>
</body>

</html>