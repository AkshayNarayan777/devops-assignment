# Scaling strategy and resource allocation

## Goals

1. A website stays up during traffic spikes, deployments and node maintenance.
2. One tenant can never use up the resources of the others ("noisy neighbour").
3. Everything fits on a 16 GB laptop for the demo, using the same settings that
   would carry over to a real cluster.

## Per-pod resources

| | CPU | Memory | Why |
|---|---|---|---|
| request | 100m | 96Mi | What the scheduler reserves. A Flask + gunicorn pod typically idles at a few millicores and 40–60Mi, so this leaves room without wasting the node. Check real usage with `kubectl top pods -A`. |
| limit | 300m | 192Mi | Caps a single pod. CPU over the limit is throttled (not killed); memory over the limit kills the pod. The 2× memory headroom avoids OOM kills on spikes. |

**Quality of Service class:** *Burstable* (request < limit). Pods can use spare
CPU on the node, while their requests stay guaranteed.

## Horizontal Pod Autoscaler (per website)

| Setting | Value | Reason |
|---|---|---|
| min replicas | 2 | Survives one pod crashing or being evicted; required for a meaningful PDB. |
| max replicas | 5 (user3: 4) | Bounded by the tenant quota (see below). Shows per-tenant tuning. |
| CPU target | 60% of request | Scales *before* pods hit their limit and get throttled, leaving headroom while new pods start (~5–10 s). |
| Memory target | 80% of request | Memory doesn't drop when load drops, so a higher threshold avoids scaling out for normal usage. Either metric can trigger a scale-out; HPA uses whichever needs more pods. |
| Scale up | no wait; up to +2 pods every 15 s | React fast to spikes. |
| Scale down | 60 s stabilisation; −1 pod every 30 s | Avoid flapping. (Kubernetes default is 300 s; shortened so the demo shows it. In production I would keep 300 s.) |

How the HPA decides: `desired = ceil(current × currentUtilisation / target)`.
Example: if load pushes 2 pods to 250% of their CPU request →
`ceil(2 × 250 / 60) = 9` → capped at max = **5 pods**.

## ResourceQuota (per tenant namespace)

| Resource | Hard limit | Sized for |
|---|---|---|
| requests.cpu | 1 | 5 pods × 100m + 1 rollout surge pod + 1 event Job = 650m |
| requests.memory | 1Gi | 6 × 96Mi + 64Mi = 640Mi |
| limits.cpu | 3 | 6 × 300m + 200m = 2.0 |
| limits.memory | 2Gi | 6 × 192Mi + 128Mi ≈ 1.25Gi |
| pods | 10 | max replicas + surge + Job, with room left over |
| services.loadbalancers / nodeports | 0 | tenants are only reachable through the shared ingress |
| Ingress objects | 10 | caps custom domains per tenant |

The quota is sized so the HPA can always reach its maximum *and* a rolling
update can still create its extra pod at the same time. If the quota were
tighter than `maxReplicas`, the HPA would ask for pods that the API server
refuses. The `LimitRange` gives default requests/limits to any container that
forgets them, so nothing escapes the quota.

## Uptime during updates and maintenance

| Mechanism | Protects against |
|---|---|
| Rolling update `maxSurge: 1, maxUnavailable: 0` | Deployments: a new pod must be *ready* before an old one is removed. |
| readinessProbe | Traffic going to a pod that isn't ready (including a broken new version). |
| preStop `sleep 5` + 30 s grace period | Dropped requests while a pod is shutting down. |
| PodDisruptionBudget `minAvailable: 1` | Node drains / cluster upgrades evicting every pod of a site at once. |
| Helm `--rollback-on-failure` | A bad release staying in place. |

## Whole-cluster budget (laptop)

| Component | Memory (approx.) |
|---|---|
| k3s server (API server, etcd/sqlite, Traefik, CoreDNS, metrics-server) | 700 MB |
| cert-manager (3 pods) | 120 MB |
| Prometheus + operator + kube-state-metrics + node-exporter | 600 MB |
| Grafana | 150 MB |
| Kafka (heap capped at 512 MB) + event verifier | 650 MB |
| 3 tenants × 2 pods idle (up to 13 pods under load) | 300–700 MB |
| **Total** | **≈ 2.5–3 GB used, inside a 6 GB Docker Desktop VM** |

## In production I would add

- **Cluster Autoscaler / Karpenter**, so new nodes are added when HPA pods are Pending.
- **VPA in recommendation mode** to right-size requests from real usage.
- **KEDA** to scale on requests per second or Kafka lag instead of CPU only.
- **Priority classes**: platform components above tenant workloads.
- **Tiered quotas** ("free / pro / business" plans) as values of the tenant-baseline chart.
