package main

import (
	"log"

	laravel "go.laravel.com"

	"app/bootstrap"
)

func main() {
	if err := bootstrap.ApplyCores(); err != nil {
		log.Fatal(err)
	}

	laravel.Run(bootstrap.Options())
}
