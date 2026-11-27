<?php
// Grants api.access_api + api.use_mcp to groups admins/users, api.access_api to user kicad. Idempotent.
use App\Entity\UserSystem\{User, Group};
require '/var/www/html/vendor/autoload.php';
(new Symfony\Component\Dotenv\Dotenv())->bootEnv('/var/www/html/.env');
$k = new App\Kernel($_SERVER['APP_ENV'] ?? 'prod', false); $k->boot();
$em = $k->getContainer()->get('doctrine')->getManager();
foreach (['admins', 'users'] as $g) {
  $p = $em->getRepository(Group::class)->findOneBy(['name' => $g])->getPermissions();
  $p->setPermissionValue('api', 'access_api', true); $p->setPermissionValue('api', 'use_mcp', true);
}
$em->getRepository(User::class)->findOneBy(['name' => 'kicad'])->getPermissions()->setPermissionValue('api', 'access_api', true);
$em->flush();
echo "ok\n";
