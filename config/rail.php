<?php // Icon rail and top bar shared by the signed-in pages.
function rail(string $active, string $crumb, string $extra = ''): void {
    $u = $_SESSION['user'];
    $links = ['dashboard' => ['owner.php#Dashboard', 'Dashboard', ['owner']],
        'point_of_sale' => ['pos.php', 'Register', ['owner', 'cashier']],
        'local_cafe' => ['owner.php#Menu', 'Menu', ['owner']],
        'inventory_2' => ['owner.php#Stock', 'Inventory', ['owner']],
        'receipt_long' => ['kitchen.php', 'Kitchen queue', ['owner', 'cashier', 'kitchen']]];
    echo '<nav class="rail">';
    foreach ($links as $icon => [$href, $label, $roles]) {
        if (in_array($u['role'], $roles, true)) {
            echo "<a href=\"$href\" title=\"$label\" aria-label=\"$label\" class=\"ic" . ($icon === $active ? ' on' : '') . "\">$icon</a>";
        }
    }
    echo '<button class="ic" title="Sign out" aria-label="Sign out" onclick="logout()">logout</button></nav>';
    echo "<header><span class=\"crumb\">$crumb</span><span id=\"net\" class=\"pill\" role=\"status\"></span>$extra<span>"
        . htmlspecialchars(($u['full_name'] ?? '') . ' · ' . ucfirst($u['role'])) . '</span></header>';
}
