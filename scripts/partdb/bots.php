<?php
// Creates (or reuses) bot users and mints one API token each. Prints JSON {user: token} on stdout, nothing else.
use App\Entity\UserSystem\{User, Group, ApiToken, ApiTokenLevel};
require '/var/www/html/vendor/autoload.php';
(new Symfony\Component\Dotenv\Dotenv())->bootEnv('/var/www/html/.env');
$k = new App\Kernel($_SERVER['APP_ENV'] ?? 'prod', false); $k->boot();
$em = $k->getContainer()->get('doctrine')->getManager();
$bots = ['mcp-bot' => ['users', ApiTokenLevel::EDIT], 'kicad' => ['readonly', ApiTokenLevel::READ_ONLY]];
$out = [];
foreach ($bots as $name => [$groupName, $level]) {
  $group = $em->getRepository(Group::class)->findOneBy(['name' => $groupName]) ?? throw new RuntimeException("group $groupName missing");
  $u = $em->getRepository(User::class)->findOneBy(['name' => $name]);
  if (!$u) { $u = new User(); $u->setName($name); $u->setGroup($group); $u->setNeedPwChange(false); $em->persist($u); }
  $t = new ApiToken(); $t->setUser($u); $t->setName('k3s-platform ' . date('Y-m-d')); $t->setLevel($level);
  $em->persist($t); $out[$name] = $t->getToken();
}
$em->flush();
echo json_encode($out);
