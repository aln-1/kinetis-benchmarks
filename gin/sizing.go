package main

import (
	"fmt"
	"os"
	"runtime"
	"strconv"
)

// Sizing holds the process and pool sizes the benchmark harness sets. The
// same rules live in laravel-go/bootstrap/sizing.go so both Go targets size
// themselves identically.
type Sizing struct {
	// Cores is GOMAXPROCS: APP_CORES, or the CPUs the runtime sees (Go's
	// default GOMAXPROCS, which honors the container's CPU limit).
	Cores int
	// Pool is the most open MySQL connections, idle ones included:
	// DB_POOL_SIZE, or Cores*16.
	Pool int
}

// sizingFromEnv reads APP_CORES and DB_POOL_SIZE and applies Cores to
// GOMAXPROCS.
func sizingFromEnv() (Sizing, error) {
	cores, err := positiveEnv("APP_CORES", runtime.GOMAXPROCS(0))
	if err != nil {
		return Sizing{}, err
	}
	pool, err := positiveEnv("DB_POOL_SIZE", cores*16)
	if err != nil {
		return Sizing{}, err
	}
	runtime.GOMAXPROCS(cores)

	return Sizing{Cores: cores, Pool: pool}, nil
}

func positiveEnv(name string, fallback int) (int, error) {
	raw := os.Getenv(name)
	if raw == "" {
		return fallback, nil
	}
	n, err := strconv.Atoi(raw)
	if err != nil || n < 1 {
		return 0, fmt.Errorf("%s is set to %q, which isn't a positive integer", name, raw)
	}

	return n, nil
}

func envOr(name, fallback string) string {
	if value := os.Getenv(name); value != "" {
		return value
	}

	return fallback
}
