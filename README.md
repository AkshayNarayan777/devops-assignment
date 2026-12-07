# Multi-Tenant Website Hosting Platform — DevOps Assignment

A local, production-style platform where each user's website runs in its own
isolated Kubernetes namespace, gets HTTPS automatically, scales on CPU/memory,
is deployed by a CI/CD pipeline with automatic rollback, and announces every
deployment on Kafka.

| Requirement | Where it lives |
|---|---|
| 3 websites in namespaces `user1`, `user2`, `user3` (Helm) | [`helm/tenant-site`](helm/tenant-site), [`tenants/`](tenants) |
| Ingress + automatic TLS | [`ingress.yaml`](helm/tenant-site/templates/ingress.yaml), [`cluster-issuers.yaml`](platform/cert-manager/cluster-issuers.yaml) |
| Probes, requests/limits, NetworkPolicies | [`deployment.yaml`](helm/tenant-site/templates/deployment.yaml), [`networkpolicy.yaml`](helm/tenant-site/templates/networkpolicy.yaml), [`tenant-baseline`](helm/tenant-baseline) |
| Dynamic domain mapping, no redeploy | [`scripts/add-domain.sh`](scripts/add-domain.sh) · explained in [`docs/dynamic-domains.md`](docs/dynamic-domains.md) |
| CI/CD: build, push, deploy per user, rollback, Kafka event | [`.github/workflows/cicd.yaml`](.github/workflows/cicd.yaml) |
| HPA, ResourceQuota, PodDisruptionBudget | [`hpa.yaml`](helm/tenant-site/templates/hpa.yaml), [`resourcequota.yaml`](helm/tenant-baseline/templates/resourcequota.yaml), [`pdb.yaml`](helm/tenant-site/templates/pdb.yaml) · explained in [`docs/scaling-strategy.md`](docs/scaling-strategy.md) |
| Load test + autoscaling proof | [`scripts/load-test.sh`](scripts/load-test.sh) |
| Prometheus + Grafana dashboards | [`platform/monitoring/`](platform/monitoring) |
| Kafka (Docker, single node), WebsiteCreated events, consumer | [`kafka/docker-compose.yaml`](kafka/docker-compose.yaml), [`app/events.py`](app/events.py), [`app/consumer.py`](app/consumer.py) |
| Proof of work | [`docs/proof/`](docs/proof) |

---

## 1. Architecture

```mermaid
flowchart LR
  dev([Developer]) -- git push --> gh[GitHub Actions]
  gh -- test + multi-arch build --> ghcr[(GHCR image registry)]
  gh -- deploy job --> runner[Self-hosted runner on the Mac]

  subgraph mac[Mac - Docker Desktop]
    runner -- helm upgrade --> k3s
    runner -- DeploymentSucceeded / RolledBack --> kafka
    subgraph k3s[k3d cluster - k3s]
      traefik[Traefik ingress<br/>kube-system]
      cm[cert-manager<br/>+ local CA]
      subgraph u1[ns: user1]
        p1[pods + HPA + PDB]
      end
      subgraph u2[ns: user2]
        p2[pods + HPA + PDB]
      end
      subgraph u3[ns: user3]
        p3[pods + HPA + PDB]
      end
      mon[Prometheus + Grafana<br/>monitoring]
    end
    kafka[(Kafka KRaft<br/>Docker)]
    verifier[event-verifier<br/>consumer]
  end

  user([Browser / curl]) -- https://userN.example.com --> traefik
  traefik --> p1 & p2 & p3
  cm -. TLS certificates .-> traefik
  p1 & p2 & p3 -. WebsiteCreated hook .-> kafka
  kafka --> verifier
  mon -. scrapes /metrics .-> p1 & p2 & p3
  ghcr -. image pull .-> k3s
```

**How a request flows:** `https://user1.example.com` → host port 443 → k3d load
balancer → Traefik → (TLS terminated with a cert-manager certificate) →
`user1` Service → a `user1` pod. NetworkPolicies allow *only* Traefik and
Prometheus to reach tenant pods.

### Key design decisions

| Decision | Why |
|---|---|
| **k3d (k3s in Docker)** instead of kind/minikube | NetworkPolicy enforcement, metrics-server and Traefik are built in, and it uses less memory, which matters on a 16 GB laptop. k3s is CNCF-certified, so the charts run unchanged on EKS/GKE/AKS. |
| **Traefik** as ingress controller | It ships with k3s and is actively maintained. The community ingress-nginx controller was retired in March 2026, so it is not a good choice for a new platform. |
| **One Helm chart, one values file per tenant** | Adding a tenant = adding a 6-line file. No copy-pasted YAML. |
| **Two charts: `tenant-baseline` + `tenant-site`** | Separation of duties: the *platform team* owns the namespace guardrails (quota, limits, default-deny network policy); the *tenant pipeline* only deploys the website and cannot change its own quota. |
| **Image tagged with the git SHA** (`sha-1a2b3c4`) | Every deployment is traceable to a commit, and rollback means "go back to a known image". `latest` is never deployed. |
| **Helm `--rollback-on-failure` + smoke test** | Two safety nets: Helm undoes a release whose pods never become ready; the pipeline undoes a release that is "ready" but serving the wrong thing. |
| **Self-hosted GitHub runner** for the deploy step | GitHub's cloud runners cannot reach a cluster on a laptop. Build/test still run in the cloud; only the deploy job runs locally. |

---

## 2. Prerequisites

- macOS (Apple Silicon or Intel) with **Docker Desktop**, at least **6 GB memory** set in *Settings → Resources*
- Tools: `brew install k3d kubectl helm hey`
- Free host ports **80** and **443**

Expected footprint for the whole stack: about **4–5 GB RAM**.

---

## 3. Quick start (about 10 minutes)

```bash
make platform   # cluster, cert-manager + CA, Kafka, Prometheus + Grafana
make hosts      # adds user1/2/3 + grafana .example.com -> 127.0.0.1 to /etc/hosts
make tenants    # onboard user1-3, build the image locally, deploy, smoke test
```

Then open https://user1.example.com, https://user2.example.com,
https://user3.example.com and https://grafana.example.com (`admin` / `yotta-admin`).

> The certificates come from a local CA. Either accept the browser warning, or
> trust the CA once:
> `sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain platform/certs/ca.crt`

```bash
kubectl get all -n user1
curl --cacert platform/certs/ca.crt https://user1.example.com/api/info
```

All shortcuts: `make help`. Full demo walk-through with the screenshots to
take: [`docs/demo-runbook.md`](docs/demo-runbook.md).

---

## 4. Part 1 — Multi-tenant deployment & dynamic domains

**Onboarding a tenant** (`scripts/onboard-tenant.sh userN`) creates:
- the namespace, with Pod Security Standard **restricted** enforced
- `ResourceQuota` (CPU, memory, pod count, max 10 Ingresses, no LoadBalancer/NodePort services)
- `LimitRange` (default requests/limits for any container that does not set them)
- `default-deny-all` NetworkPolicy + an `allow-dns-egress` policy

**Deploying the website** (`scripts/deploy-tenant.sh userN <tag>`) installs:

| Object | Purpose |
|---|---|
| Deployment | 2+ replicas, rolling update with `maxSurge: 1, maxUnavailable: 0`, non-root, read-only filesystem, all Linux capabilities dropped |
| Probes | `startupProbe` (slow start), `livenessProbe` `/healthz` (restart if hung), `readinessProbe` `/ready` (only get traffic when ready) |
| Resources | requests `100m` CPU / `96Mi`, limits `300m` / `192Mi` |
| Service + Ingress | `userN.example.com`, TLS certificate issued automatically by cert-manager, http → https redirect |
| NetworkPolicies | allow in: only from Traefik and Prometheus; allow out: only DNS and Kafka |
| HPA, PDB | see Part 3 |
| ServiceMonitor | Prometheus scrapes `/metrics` |
| Helm hook Job | publishes `WebsiteCreated` / `WebsiteUpdated` to Kafka after a successful rollout |

**Dynamic domain mapping:** a domain is just an Ingress object. Traefik picks up
new Ingress objects within seconds, and cert-manager issues their certificates,
so a domain can be added with no redeploy and no restart:

```bash
scripts/add-domain.sh user1 shop.user1.example.com     # live in ~10 seconds, with TLS
scripts/remove-domain.sh user1 shop.user1.example.com
```

The script refuses a domain that already belongs to another tenant. Full
explanation and the production design (wildcard DNS, customer CNAMEs, domain
verification): [`docs/dynamic-domains.md`](docs/dynamic-domains.md).

---

## 5. Part 2 — CI/CD pipeline

File: [`.github/workflows/cicd.yaml`](.github/workflows/cicd.yaml)

```
push ─► test ─► build (amd64+arm64 → ghcr.io/akshaynarayan777/tenant-site:sha-xxxxxxx)
          │
          └─► plan (which tenants?) ─► deploy user1 ┐
                                       deploy user2 ├─ in parallel, on the self-hosted runner
                                       deploy user3 ┘
deploy job:  helm upgrade --rollback-on-failure --wait
             ─► smoke test (HTTPS, TLS verified, right tenant, right version)
             ─► success: Kafka "DeploymentSucceeded"
             ─► failure: rollback ─► Kafka "DeploymentRolledBack" ─► job marked failed
```

| Trigger | What gets deployed |
|---|---|
| push to `main` | all tenants in `tenants/` |
| push to `tenant/user2` | only `user2` (**multi-branch** deployment) |
| manual run (*Actions → CI/CD → Run workflow*) | the tenants you type; tick *simulate_failure* for the rollback demo |
| pull request | test + build only, nothing deployed |

**Test stage:** pytest + ruff, shellcheck on all scripts, `helm lint`, and
kubeconform schema validation of the rendered manifests.

### Rollback

- **Automatic (pods unhealthy):** Helm waits up to 2 minutes for the new pods to
  become ready. If they don't, it restores the previous revision by itself.
  Because of `maxUnavailable: 0`, the old pods keep serving the whole time, so
  users never see the broken version.
- **Automatic (smoke test fails):** the pipeline runs `helm rollback`.
- **Manual:** `scripts/rollback.sh user1` (previous revision) or
  `scripts/rollback.sh user1 3` (specific revision). `helm history user1 -n user1`
  lists revisions.

**Demo:** run the workflow manually with `simulate_failure = true`. The new
pods report "not ready", the deploy times out, Helm rolls back, the pipeline
publishes `DeploymentRolledBack`, and the site stays up on the old version.

Runner setup: [`docs/demo-runbook.md#3-cicd`](docs/demo-runbook.md#3-cicd).

---

## 6. Part 3 — Scaling, resources, observability

- **HPA per website:** 2–5 pods (user3: 2–4), scale out at 60% average CPU *or*
  80% average memory (percent of requests). Fast scale-up (+2 pods / 15 s),
  slower scale-down (60 s window, −1 pod / 30 s) to avoid flapping.
- **ResourceQuota per tenant:** caps CPU, memory and pods, so one tenant's
  traffic spike cannot starve the others.
- **PodDisruptionBudget:** `minAvailable: 1`, so node drains and upgrades
  always leave at least one pod serving.
- **Load test:** `make load-test T=user1` sends 20 parallel users at the
  CPU-heavy `/load` endpoint for 3 minutes, and logs HPA and pod counts every
  10 s into `docs/proof/`.
- **Grafana:** "Tenant Websites" dashboard (requests/s, p50/p95 latency, 5xx
  ratio, HPA current/desired/max replicas, CPU vs target, memory, quota usage,
  with a tenant selector), plus the built-in cluster dashboards (*Kubernetes /
  Compute Resources / …*).

Numbers and reasoning: [`docs/scaling-strategy.md`](docs/scaling-strategy.md).

---

## 7. Part 4 — Kafka event-driven pipeline

- **Kafka 4.1** single node in KRaft mode (no ZooKeeper) via Docker Compose,
  topic `website-events` (3 partitions, message key = tenant so each tenant's
  events stay in order).
- **Producers:**
  - the **app image** publishes `WebsiteCreated` (first install) /
    `WebsiteUpdated` (upgrades) from a Helm post-install/post-upgrade hook Job.
    The Job runs once per successful deployment, not once per pod.
  - the **pipeline** publishes `DeploymentSucceeded` / `DeploymentRolledBack`
    with the commit, run link and actor.
- **Consumers:** the `event-verifier` container checks each event's fields
  (`docker logs -f event-verifier`), and `scripts/kafka-consume.sh` dumps
  the topic.

Event format (shared by both producers):

```json
{"id":"7c9e…","type":"WebsiteCreated","source":"platform/tenant-site",
 "time":"2026-12-07T10:15:02Z","tenant":"user1","version":"sha-1a2b3c4",
 "data":{"namespace":"user1","release_revision":"1","hosts":["user1.example.com"]}}
```

How pods reach Kafka, which runs outside the cluster: Kafka has a fixed IP on
the Docker network that k3d also uses, and a selector-less Service
(`kafka.platform.svc.cluster.local`) plus an EndpointSlice points at it. Kafka
advertises a different address per listener (pods, other containers, the Mac),
so every client gets an address it can resolve.

---

## 8. Repository layout

```
app/                    Flask app, Kafka producer/consumer, Dockerfile, tests
helm/tenant-baseline/   namespace guardrails (quota, limits, default-deny)  - platform team
helm/tenant-site/       the website chart                                   - tenant pipeline
tenants/                one values file per tenant
platform/               k3d config, cert-manager CA, Kafka Service, monitoring values + dashboard
kafka/                  docker-compose for Kafka + event verifier
scripts/                setup, onboard, deploy, smoke test, rollback, domains, load test, proof
.github/workflows/      CI/CD pipeline
docs/                   domain mapping, scaling strategy, demo runbook, proof
```

---

## 9. What I would add for production

- **GitOps** (Argo CD / Flux) instead of push-based `helm upgrade` from CI.
- **Real DNS + certificates:** wildcard DNS `*.example.com`, Let's Encrypt
  (DNS-01 for the wildcard), ExternalDNS, and TXT-record domain verification
  for customer domains.
- **Per-tenant deploy identity:** a ServiceAccount + RoleBinding per namespace
  for CI (OIDC to the cluster) instead of an admin kubeconfig.
- **Image security:** Trivy scan in CI, cosign signing, an admission policy
  (Kyverno) that only allows signed images from GHCR.
- **Managed Kafka** (MSK / Confluent) with 3 brokers, schema registry, TLS/SASL.
- **Alerting:** Alertmanager → Slack/PagerDuty on SLO burn, plus a Kafka-driven
  notifier service.
- **Cilium or Calico** network plugin and the Gateway API instead of Ingress.
- **Multi-node cluster** with topology spread across zones (the chart already
  sets `topologySpreadConstraints`).

---

## 10. Teardown

```bash
make teardown
```
