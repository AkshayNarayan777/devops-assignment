# Shortcuts for the scripts in scripts/. Run `make help` to list them.
SHELL := /bin/bash
TENANTS ?= user1 user2 user3
T ?= user1

.DEFAULT_GOAL := help

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}'

platform: ## Create cluster + cert-manager + Kafka + Prometheus/Grafana
	bash scripts/setup-platform.sh all

hosts: ## Add the demo domains to /etc/hosts (asks for sudo)
	bash scripts/hosts.sh --apply

onboard: ## Onboard all tenants (namespace, quota, limits, default-deny)
	@for t in $(TENANTS); do bash scripts/onboard-tenant.sh $$t; done

image: ## Build the website image locally and load it into k3d
	bash scripts/build-local-image.sh

tenants: onboard image ## Onboard + build + deploy all 3 websites, then smoke test them
	@for t in $(TENANTS); do bash scripts/deploy-tenant.sh $$t; done
	@for t in $(TENANTS); do bash scripts/smoke-test.sh $$t; done

deploy: ## Deploy one tenant: make deploy T=user2
	bash scripts/deploy-tenant.sh $(T)

smoke: ## Smoke test one tenant: make smoke T=user2
	bash scripts/smoke-test.sh $(T)

rollback: ## Roll back one tenant to its previous revision: make rollback T=user1
	bash scripts/rollback.sh $(T)

domain: ## Map a custom domain: make domain T=user1 D=shop.user1.example.com
	bash scripts/add-domain.sh $(T) $(D)

load-test: ## Load test one tenant and record autoscaling: make load-test T=user1
	bash scripts/load-test.sh $(T)

events: ## Show all Kafka events
	bash scripts/kafka-consume.sh

proof: ## Save proof-of-work command outputs to docs/proof/
	bash scripts/collect-proof.sh $(TENANTS)

grafana: ## Print the Grafana URL and login
	@echo "https://grafana.example.com  (admin / yotta-admin)"

test: ## Run app unit tests
	cd app && python3 -m pytest -q

teardown: ## Delete the cluster, Kafka and network
	bash scripts/teardown.sh

.PHONY: help platform hosts onboard image tenants deploy smoke rollback domain load-test events proof grafana test teardown
