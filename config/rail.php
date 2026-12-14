<?php
function rail(string $active, string $crumb, string $extra = ''): void {
    $u = $_SESSION['user'];
    $svg = ['dashboard' => 'M3 13h8V3H3v10zm0 8h8v-6H3v6zm10 0h8V11h-8v10zm0-18v6h8V3h-8z',
        'point_of_sale' => 'M17 2H7a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V4a2 2 0 0 0-2-2zM9 18H7v-2h2v2zm0-4H7v-2h2v2zm4 4h-2v-2h2v2zm0-4h-2v-2h2v2zm4 4h-2v-6h2v6zM17 9H7V5h10v4z',
        'local_cafe' => 'M4 3h13v9a5 5 0 0 1-5 5H9a5 5 0 0 1-5-5V3zm13 2h2a2 2 0 0 1 0 5h-2V5zM3 20h16v2H3z',
        'inventory_2' => 'M20 2H4a1 1 0 0 0-1 1v4h18V3a1 1 0 0 0-1-1zM4 9v11a1 1 0 0 0 1 1h14a1 1 0 0 0 1-1V9H4zm6 3h4v2h-4v-2z',
        'receipt_long' => 'M6 2h12v2H6zM5 6h14v16l-2-1.5-2 1.5-2-1.5-2 1.5-2-1.5L5 22V6zm3 3v2h8V9H8zm0 4v2h8v-2H8z',
        'logout' => 'M10 17l1.4-1.4-2.6-2.6H20v-2H8.8l2.6-2.6L10 7l-5 5 5 5zM4 5h8V3H4a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h8v-2H4V5z'];
    $links = ['dashboard' => ['owner.php#Dashboard', 'Dashboard', ['owner']],
        'point_of_sale' => ['pos.php', 'Register', ['owner', 'cashier']],
        'local_cafe' => ['owner.php#Menu', 'Menu', ['owner']],
        'inventory_2' => ['owner.php#Stock', 'Inventory', ['owner']],
        'receipt_long' => ['kitchen.php', 'Kitchen', ['owner', 'cashier', 'kitchen']]];
    $ico = fn($k) => '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="' . $svg[$k] . '"/></svg>';
    echo '<nav class="rail"><img class="mark" src="assets/logo.png" alt="NOMIMONO">';
    foreach ($links as $icon => [$href, $label, $roles]) {
        if (in_array($u['role'], $roles, true)) {
            echo "<a href=\"$href\" aria-label=\"$label\" data-i=\"$icon\" class=\"ic" . ($icon === $active ? ' on' : '') . "\">" . $ico($icon) . "$label</a>";
        }
    }
    echo '<button class="ic" aria-label="Sign out" onclick="logout()">' . $ico('logout') . 'Sign out</button></nav>';
    echo "<header><span class=\"crumb\">$crumb</span><span id=\"net\" class=\"pill\" role=\"status\"></span>$extra<span>"
        . htmlspecialchars(($u['full_name'] ?? '') . ' · ' . ucfirst($u['role'])) . '</span></header>';
}