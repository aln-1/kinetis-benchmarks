<?php

declare(strict_types=1);

namespace App\Controller;

use Hyperf\DbConnection\Db;
use Hyperf\HttpMessage\Stream\SwooleStream;
use Hyperf\HttpServer\Contract\RequestInterface;
use Hyperf\HttpServer\Contract\ResponseInterface;
use Psr\Http\Message\ResponseInterface as Psr7Response;

/**
 * The six routes (README, "The six test types"), on Hyperf's query
 * builder (Db::table(), no models) over hyperf/db-connection's coroutine
 * pool. Reference implementation: slim/src/routes.php.
 */
final class BenchmarkController
{
    public function __construct(private ResponseInterface $response)
    {
    }

    public function json(): Psr7Response
    {
        return $this->jsonResponse(['message' => 'Hello, World!']);
    }

    public function plaintext(): Psr7Response
    {
        return $this->response
            ->withHeader('Content-Type', 'text/plain')
            ->withBody(new SwooleStream('Hello, World!'));
    }

    public function db(): Psr7Response
    {
        return $this->jsonResponse($this->randomWorld());
    }

    public function queries(RequestInterface $request): Psr7Response
    {
        $count = self::clampedQueryCount($request);

        $worlds = [];
        for ($i = 0; $i < $count; $i++) {
            $worlds[] = $this->randomWorld();
        }

        return $this->jsonResponse($worlds);
    }

    public function updates(RequestInterface $request): Psr7Response
    {
        $count = self::clampedQueryCount($request);

        $worlds = [];
        for ($i = 0; $i < $count; $i++) {
            $world = $this->randomWorld();
            $world['randomNumber'] = random_int(1, 10000);
            Db::table('world')
                ->where('id', $world['id'])
                ->update(['randomNumber' => $world['randomNumber']]);
            $worlds[] = $world;
        }

        return $this->jsonResponse($worlds);
    }

    public function fortunes(): Psr7Response
    {
        $fortunes = [];
        foreach (Db::table('fortune')->get(['id', 'message']) as $row) {
            $fortunes[] = ['id' => (int) $row->id, 'message' => (string) $row->message];
        }
        $fortunes[] = ['id' => 0, 'message' => 'Additional fortune added at request time.'];

        usort($fortunes, static fn (array $a, array $b): int => strcmp($a['message'], $b['message']));

        $html = "<!DOCTYPE html>\n<html>\n<head><title>Fortunes</title></head>\n<body>\n<table>\n"
            . "<tr><th>id</th><th>message</th></tr>\n";
        foreach ($fortunes as $fortune) {
            $html .= '<tr><td>' . $fortune['id'] . '</td><td>'
                . htmlspecialchars($fortune['message'], ENT_QUOTES, 'UTF-8') . "</td></tr>\n";
        }
        $html .= "</table>\n</body>\n</html>\n";

        return $this->response
            ->withHeader('Content-Type', 'text/html; charset=utf-8')
            ->withBody(new SwooleStream($html));
    }

    /**
     * @return array{id: int, randomNumber: int}
     */
    private function randomWorld(): array
    {
        $row = Db::table('world')
            ->where('id', random_int(1, 10000))
            ->first(['id', 'randomNumber']);

        return ['id' => (int) $row->id, 'randomNumber' => (int) $row->randomNumber];
    }

    private function jsonResponse(array $data): Psr7Response
    {
        return $this->response
            ->withHeader('Content-Type', 'application/json')
            ->withBody(new SwooleStream(json_encode($data, JSON_THROW_ON_ERROR)));
    }

    /** queries=N clamped to 1..500; missing or non-numeric is 1. */
    private static function clampedQueryCount(RequestInterface $request): int
    {
        $raw = $request->query('queries');

        if (! is_numeric($raw)) {
            return 1;
        }

        return max(1, min(500, (int) $raw));
    }
}
