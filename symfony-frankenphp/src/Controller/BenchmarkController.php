<?php

declare(strict_types=1);

namespace App\Controller;

use Doctrine\DBAL\Connection;
use Doctrine\DBAL\ParameterType;
use Doctrine\DBAL\Statement;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\Routing\Attribute\Route;
use Twig\Environment;

final class BenchmarkController
{
    private const string SELECT_WORLD = 'SELECT id, randomNumber FROM world WHERE id = ?';
    private const string UPDATE_WORLD = 'UPDATE world SET randomNumber = ? WHERE id = ?';

    public function __construct(
        private readonly Connection $db,
        private readonly Environment $twig,
    ) {
    }

    #[Route('/json', name: 'bench_json', methods: ['GET'])]
    public function json(): JsonResponse
    {
        return new JsonResponse(['message' => 'Hello, World!']);
    }

    #[Route('/plaintext', name: 'bench_plaintext', methods: ['GET'])]
    public function plaintext(): Response
    {
        return new Response('Hello, World!', 200, ['Content-Type' => 'text/plain']);
    }

    #[Route('/db', name: 'bench_db', methods: ['GET'])]
    public function db(): JsonResponse
    {
        return new JsonResponse($this->randomWorld($this->db->prepare(self::SELECT_WORLD)));
    }

    #[Route('/queries', name: 'bench_queries', methods: ['GET'])]
    public function queries(Request $request): JsonResponse
    {
        $count = self::queryCount($request);
        $select = $this->db->prepare(self::SELECT_WORLD);

        $rows = [];
        for ($i = 0; $i < $count; $i++) {
            $rows[] = $this->randomWorld($select);
        }

        return new JsonResponse($rows);
    }

    #[Route('/updates', name: 'bench_updates', methods: ['GET'])]
    public function updates(Request $request): JsonResponse
    {
        $count = self::queryCount($request);
        $select = $this->db->prepare(self::SELECT_WORLD);
        $update = $this->db->prepare(self::UPDATE_WORLD);

        $rows = [];
        for ($i = 0; $i < $count; $i++) {
            $row = $this->randomWorld($select);
            $row['randomNumber'] = random_int(1, 10000);

            // One UPDATE per row, never batched (TechEmpower's rule).
            $update->bindValue(1, $row['randomNumber'], ParameterType::INTEGER);
            $update->bindValue(2, $row['id'], ParameterType::INTEGER);
            $update->executeStatement();

            $rows[] = $row;
        }

        return new JsonResponse($rows);
    }

    #[Route('/fortunes', name: 'bench_fortunes', methods: ['GET'])]
    public function fortunes(): Response
    {
        $fortunes = $this->db->fetchAllAssociative('SELECT id, message FROM fortune');
        $fortunes[] = ['id' => 0, 'message' => 'Additional fortune added at request time.'];

        usort($fortunes, static fn (array $a, array $b): int => $a['message'] <=> $b['message']);

        return new Response(
            $this->twig->render('fortunes.html.twig', ['fortunes' => $fortunes]),
            200,
            ['Content-Type' => 'text/html; charset=utf-8'],
        );
    }

    /**
     * @return array{id: int, randomNumber: int}
     */
    private function randomWorld(Statement $select): array
    {
        $select->bindValue(1, random_int(1, 10000), ParameterType::INTEGER);
        $row = $select->executeQuery()->fetchAssociative();

        return [
            'id' => (int) $row['id'],
            'randomNumber' => (int) $row['randomNumber'],
        ];
    }

    /**
     * Missing or non-numeric -> 1, otherwise clamped to 1..500 (the same
     * rule as slim/src/routes.php).
     */
    private static function queryCount(Request $request): int
    {
        $raw = $request->query->get('queries');

        if ($raw === null || !is_numeric($raw)) {
            return 1;
        }

        return max(1, min(500, (int) $raw));
    }
}
