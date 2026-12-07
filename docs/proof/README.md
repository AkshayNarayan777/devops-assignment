# Proof of work

Screenshots and command outputs from a real run of the platform.
How each one was produced: [`../demo-runbook.md`](../demo-runbook.md).

| Requirement | Evidence |
|---|---|
| Multi-tenant websites deployed | `01-kubectl-get-all.png`, `02-curl-access.png`, `03-05-browser-*.png`, `01-cluster.txt`, `02-tenant-*.txt`, `03-access-curl.txt` |
| TLS, NetworkPolicies, quotas | `06-tls-networkpolicy.png`, `04-network-isolation.txt` |
| Dynamic domain mapping | `07-dynamic-domain.png` |
| CI/CD deploy, multi-branch | `08-pipeline-success.png`, `09-deploy-log.png`, `10-branch-deploy.png` |
| CI/CD rollback | `11-rollback-pipeline.png`, `12-rollback-log.png`, `13-helm-history.png`, `14-uptime-during-rollback.png` |
| Scaling under load | `15-hpa-scaling.png`, `hpa-watch-*.log`, `load-*.txt`, `05-scaling.txt` |
| Observability dashboards | `16-grafana-tenant-dashboard.png`, `17-grafana-cluster.png` |
| Kafka events published/consumed | `18-kafka-events.png`, `19-event-verifier.png`, `06-kafka-events.txt` |
