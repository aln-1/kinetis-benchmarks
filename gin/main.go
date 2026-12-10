// Command gin serves the benchmark endpoints with Gin and GORM.
package main

import (
	"embed"
	"html/template"
	"log"
	"net"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/go-sql-driver/mysql"
	gormmysql "gorm.io/driver/mysql"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"
)

//go:embed templates
var templates embed.FS

func main() {
	sizing, err := sizingFromEnv()
	if err != nil {
		log.Fatal(err)
	}

	db, err := openDatabase(sizing.Pool)
	if err != nil {
		log.Fatalf("connecting to MySQL: %v", err)
	}

	tmpl := template.Must(template.ParseFS(templates, "templates/*.html"))

	gin.SetMode(gin.ReleaseMode)
	router := newRouter(gormStore{db: db}, tmpl)

	log.Printf("gin listening on 0.0.0.0:8080 (GOMAXPROCS=%d, DB pool=%d)", sizing.Cores, sizing.Pool)
	log.Fatal(router.Run("0.0.0.0:8080"))
}

// openDatabase opens the GORM connection. The driver settings match the ones
// Laravel Go's MySQL driver (go.laravel.com/db/mysql) applies, so both Go
// targets talk to MySQL the same way, and the pool is sized the way
// db.Config.Apply sizes Laravel Go's.
func openDatabase(pool int) (*gorm.DB, error) {
	cfg := mysql.NewConfig()
	cfg.Net = "tcp"
	cfg.Addr = net.JoinHostPort(envOr("DB_HOST", "127.0.0.1"), envOr("DB_PORT", "3306"))
	cfg.DBName = envOr("DB_NAME", "tfbench")
	cfg.User = envOr("DB_USER", "tfbench")
	cfg.Passwd = envOr("DB_PASSWORD", "tfbench")
	cfg.ParseTime = true
	cfg.Loc = time.UTC
	cfg.Params = map[string]string{"time_zone": "'+00:00'"}
	cfg.ClientFoundRows = true
	cfg.Timeout = 10 * time.Second

	db, err := gorm.Open(gormmysql.New(gormmysql.Config{DSNConfig: cfg}), &gorm.Config{
		PrepareStmt: true,
		// Each UPDATE runs on its own, as Laravel Go's runs it, instead of
		// inside the BEGIN/COMMIT GORM wraps around every write by default.
		SkipDefaultTransaction: true,
		Logger:                 logger.Default.LogMode(logger.Silent),
	})
	if err != nil {
		return nil, err
	}

	sqlDB, err := db.DB()
	if err != nil {
		return nil, err
	}
	sqlDB.SetMaxOpenConns(pool)
	sqlDB.SetMaxIdleConns(pool)
	sqlDB.SetConnMaxIdleTime(5 * time.Minute)
	sqlDB.SetConnMaxLifetime(0)

	return db, nil
}
