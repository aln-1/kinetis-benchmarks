<?php

declare(strict_types=1);

use App\Controller\BenchmarkController;
use Hyperf\HttpServer\Router\Router;

Router::get('/json', [BenchmarkController::class, 'json']);
Router::get('/plaintext', [BenchmarkController::class, 'plaintext']);
Router::get('/db', [BenchmarkController::class, 'db']);
Router::get('/queries', [BenchmarkController::class, 'queries']);
Router::get('/updates', [BenchmarkController::class, 'updates']);
Router::get('/fortunes', [BenchmarkController::class, 'fortunes']);
