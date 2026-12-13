<?php require __DIR__ . '/../config/auth.php';
$role = $_SESSION['user']['role'] ?? null;
if ($role) {
    header('Location: ' . ($role === 'owner' ? 'owner.php' : ($role === 'kitchen' ? 'kitchen.php' : 'pos.php')));
    exit;
} ?>
<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>NOMI sign in</title>
<link rel="stylesheet" href="assets/style.css">

<body class="login">
    <form id="f" class="card">
        <h1>NOMIMONO</h1>
        <p>Sign in to start your shift.</p>
        <label>Username<input name="username" required autocomplete="username"></label>
        <label>Password<input name="password" type="password" required></label>
        <button class="primary">Sign in</button>
        <p id="msg" role="alert"></p>
    </form>
    <script src="assets/app.js"></script>
    <script>
        f.onsubmit = async e => {
            e.preventDefault();
            try {
                await api('auth', {
                    action: 'login',
                    ...Object.fromEntries(new FormData(f))
                });
                location.reload()
            } catch (x) {
                msg.textContent = x.message
            }
        };
    </script>
</body>

</html>