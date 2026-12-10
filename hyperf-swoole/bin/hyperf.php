#!/usr/bin/env php
<?php

declare(strict_types=1);

// Hyperf skeleton entry point, minus its development-time
// error_reporting(E_ALL)/display_errors overrides: the image's
// php.ini-production settings stay in force.
ini_set('memory_limit', '1G');

! defined('BASE_PATH') && define('BASE_PATH', dirname(__DIR__, 1));

require BASE_PATH . '/vendor/autoload.php';

! defined('SWOOLE_HOOK_FLAGS') && define('SWOOLE_HOOK_FLAGS', Hyperf\Engine\DefaultOption::hookFlags());

(function () {
    Hyperf\Di\ClassLoader::init();
    /** @var Psr\Container\ContainerInterface $container */
    $container = require BASE_PATH . '/config/container.php';

    $application = $container->get(Hyperf\Contract\ApplicationInterface::class);
    $application->run();
})();
