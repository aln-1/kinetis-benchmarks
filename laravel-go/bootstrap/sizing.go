package bootstrap

import (
	"errors"
	"fmt"
	"os"
	"runtime"
	"strconv"
)

// ApplyCores sets GOMAXPROCS to APP_CORES. Without APP_CORES, GOMAXPROCS
// keeps Go's default: the CPUs the runtime sees, within the container's CPU
// limit. Call it before laravel.Run, because configure sizes the database
// pool from GOMAXPROCS. gin/sizing.go applies the same rules.
func ApplyCores() error {
	raw := os.Getenv("APP_CORES")
	if raw == "" {
		return nil
	}
	cores, err := parsePositive(raw)
	if err != nil {
		return fmt.Errorf("APP_CORES is set to %q, which %w", raw, err)
	}
	runtime.GOMAXPROCS(cores)

	return nil
}

// defaultPoolSize is DB_POOL_SIZE's fallback: 16 connections per core.
func defaultPoolSize() int {
	return runtime.GOMAXPROCS(0) * 16
}

func parsePositive(value string) (int, error) {
	n, err := strconv.Atoi(value)
	if err != nil || n < 1 {
		return 0, errors.New("isn't a positive whole number")
	}

	return n, nil
}
