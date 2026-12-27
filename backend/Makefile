# lensDM backend. Environments: see ENVIRONMENTS.md.
COMPOSE := docker compose -f docker-compose.dev.yml
DEV_ENV := set -a; . ./.env.example; [ ! -f .env ] || . ./.env; set +a;

TEST_DATABASE_URL ?= postgres://lensdm:lensdm@localhost:5432/lensdm_test?sslmode=disable
R2_TEST_ENDPOINT  ?= http://localhost:9000

.PHONY: help up down run phone docs people end-trial test db-reset local local-down load deploy

help: ## Show these commands
	@grep -E '^[a-z-]+:.*##' $(MAKEFILE_LIST) | sed 's/:.*## /\t/' | expand -t 12

up: ## Start Postgres and file storage in Docker
	@$(COMPOSE) up -d --wait postgres minio
	@$(COMPOSE) run --rm minio-init >/dev/null

down: ## Stop them (data is kept)
	$(COMPOSE) down

run: up ## Run the API on the dev environment
	$(DEV_ENV) go run -tags devlogin ./cmd/api

# The Mac's own name on the Wi-Fi. It stays the same when its address changes. In
# lowercase, because iOS sends it so and upload links are signed with it.
MAC_HOST = $(shell scutil --get LocalHostName | tr A-Z a-z).local

phone: export STORAGE_HOST = 0.0.0.0
phone: up ## Like run, for your own iPhone on the same Wi-Fi (home only: see ios/README.md)
	@echo 'LENSDM_MAC_HOST = $(MAC_HOST)' > ../ios/Local.xcconfig
	@echo 'Open to your Wi-Fi as $(MAC_HOST). Now run the app on your iPhone from Xcode.'
	$(DEV_ENV) export LISTEN_HOST= R2_ENDPOINT=http://$(MAC_HOST):9000 WEBSITE_URL=http://$(MAC_HOST):8082 \
		R2_PUBLIC_BASE_URL=http://$(MAC_HOST):9000/$$R2_MEDIA_BUCKET; go run -tags devlogin ./cmd/api

people: ## Add made-up people to a running dev server; TO=<username> also sends you interests
	go run ./cmd/people -to "$(TO)"

end-trial: ## End the free month of TO=<username> on the dev database, to try paying
	@echo "UPDATE accounts SET trial_ends_at = NOW() WHERE person_id = (SELECT person_id FROM profiles WHERE handle IN (:'handle', :'handle' || '.lens') ORDER BY handle = :'handle' DESC LIMIT 1)" \
		| $(COMPOSE) exec -T postgres psql -U lensdm -d lensdm -v handle="$(TO)"

docs: up ## Run the API with docs at http://localhost:8080/docs
	$(DEV_ENV) go run -tags devdocs,devlogin ./cmd/api

test: up ## Run every test on the separate lensdm_test database
	@$(COMPOSE) exec -T postgres psql -U lensdm -d lensdm -tAc "SELECT 1 FROM pg_database WHERE datname = 'lensdm_test'" | grep -q 1 \
		|| $(COMPOSE) exec -T postgres createdb -U lensdm lensdm_test
	TEST_DATABASE_URL='$(TEST_DATABASE_URL)' R2_TEST_ENDPOINT='$(R2_TEST_ENDPOINT)' \
		go test -race -count=1 ./...
	TEST_DATABASE_URL='$(TEST_DATABASE_URL)' go test -race -count=1 -tags devlogin -run TestDev ./internal/auth ./internal/plans

db-reset: up ## Erase the dev database (the next run recreates it)
	$(COMPOSE) exec -T postgres psql -U lensdm -d lensdm -v ON_ERROR_STOP=1 -c 'DROP SCHEMA public CASCADE' -c 'CREATE SCHEMA public'

local: ## Run the production setup on this Mac and check it
	./deploy/local.sh up
	./deploy/local.sh check

local-down: ## Stop it and erase its data
	./deploy/local.sh down

load: ## Measure how much the local environment can take (erases its data)
	go run ./cmd/loadtest

deploy: ## Test, back up, and put this commit on the server
	./deploy/deploy.sh
