# Demo runbook: run everything and capture the proof

Follow these steps in order. Each step lists the **screenshots** to take.
Save screenshots into `docs/proof/` with the suggested file names.
`scripts/collect-proof.sh` also saves all command outputs as text files there.

Budget: about 1.5–2 hours, including GitHub setup.

---

## 0. One-time setup on the Mac

1. Docker Desktop → *Settings → Resources* → Memory **6 GB** → *Apply & restart*.
2. Install the tools:
   ```bash
   brew install k3d kubectl helm hey
   ```
3. Free up ports 80 and 443 (stop any local nginx/Apache).
4. Close heavy apps (extra Chrome tabs, Slack) while the stack runs.

## 1. Platform + 3 websites

```bash
cd ~/Desktop/Yotta-assignment
chmod +x scripts/*.sh   # make the scripts executable (also needed before git add)
make platform        # ~5-7 min the first time (image downloads)
make hosts           # asks for your sudo password
make tenants         # onboard + build + deploy + smoke test user1-3
```

Check it works:
```bash
kubectl get all -n user1
kubectl get all -n user2
kubectl get all -n user3
for u in user1 user2 user3; do curl -s --cacert platform/certs/ca.crt https://$u.example.com/api/info; echo; done
```

📸 **Screenshots**
- `01-kubectl-get-all.png`: the three `kubectl get all -n userN` outputs
- `02-curl-access.png`: the curl loop above
- `03-browser-user1.png` … `05-browser-user3.png`: each site in the browser (padlock visible if you trusted the CA)
- `06-tls-networkpolicy.png`: `kubectl get ingress,certificate,networkpolicy,resourcequota,pdb,hpa -n user1`

## 2. Dynamic domain mapping

```bash
scripts/add-domain.sh user1 shop.user1.example.com
kubectl get ingress -n user1
scripts/add-domain.sh user2 shop.user1.example.com   # refused: belongs to user1
```

📸 `07-dynamic-domain.png`: the add-domain output (certificate issued, curl OK), plus the refused attempt.

## 3. CI/CD

### 3.1 Create the GitHub repo and push

```bash
cd ~/Desktop/Yotta-assignment
git init -b main
git add .
git commit -m "Multi-tenant hosting platform: Helm, CI/CD, HPA, Kafka, observability"
gh repo create AkshayNarayan777/yotta-devops-assignment --public --source . --push
# (or create the repo on github.com and: git remote add origin ... && git push -u origin main)
```

The first push starts the pipeline. **test** and **build** run on GitHub's
cloud runners. **deploy** waits until the runner below is online.

### 3.2 Make the image public (one time)

After the first **build** job finishes: GitHub → your profile → *Packages* →
`tenant-site` → *Package settings* → *Change visibility* → **Public**.
The local cluster can then pull it without credentials.

### 3.3 Start a self-hosted runner on the Mac

GitHub repo → *Settings → Actions → Runners → New self-hosted runner* →
**macOS**, **ARM64**. Run the commands shown there in a new folder outside
the repo, e.g. `~/actions-runner`. When `config.sh` asks:
- runner name: `akshay-mac`
- **additional labels: `yotta-local`** (the workflow targets this label)

Then start it in that terminal and leave it open:
```bash
./run.sh
```
The runner must see `kubectl`, `helm` and `docker`. If Homebrew is at
`/opt/homebrew/bin`, it is picked up from your shell's PATH when you run
`config.sh` from a normal terminal.

> Security note: self-hosted runners on **public** repos should never run code
> from forks. In this workflow, the deploy job only runs on `push` and manual
> runs, never on `pull_request`. Also set *Settings → Actions → General →
> "Require approval for all external contributors"*.

Re-run the first pipeline (*Actions → the run → Re-run all jobs*) or push any
change.

📸 `08-pipeline-success.png`: the run graph (test → build → plan → deploy user1/2/3 all green)
📸 `09-deploy-log.png`: a deploy job log showing helm upgrade, the smoke test, and *Kafka event: DeploymentSucceeded*

### 3.4 Multi-branch deployment

```bash
git checkout -b tenant/user2
echo "# trigger" >> tenants/user2.yaml
git commit -am "user2: redeploy"
git push -u origin tenant/user2
git checkout main
```

📸 `10-branch-deploy.png`: the run shows only **Deploy user2**.

### 3.5 Rollback demo

*Actions → CI/CD → Run workflow* → tenants: `user1`, **simulate_failure: ✔** → Run.

While it runs, show that the site stays up:
```bash
while true; do curl -s --cacert platform/certs/ca.crt https://user1.example.com/api/info | grep -o '"version":"[^"]*"'; sleep 2; done
kubectl get pods -n user1 -w        # new pod stays 0/1 Ready, old pods keep serving
```
After about 2 minutes Helm rolls back and the job fails, as it should.

📸 `11-rollback-pipeline.png`: failed deploy job with the *Kafka event: DeploymentRolledBack* step
📸 `12-rollback-log.png`: log lines showing the release failed and was rolled back
📸 `13-helm-history.png`: `helm history user1 -n user1` showing the failed and rolled-back revisions
📸 `14-uptime-during-rollback.png`: the curl loop still returning the old version

## 4. Autoscaling

Open Grafana → *Dashboards → Tenant Websites* (tenant: user1, last 15 min).
In a second terminal: `kubectl get hpa -n user1 -w`.

```bash
make load-test T=user1      # 3 min of load + 2.5 min cool-down
```

📸 `15-hpa-scaling.png`: the `kubectl get hpa -w` terminal (REPLICAS 2 → 5, then back down)
📸 `16-grafana-tenant-dashboard.png`: replicas and CPU panels during the load
📸 `17-grafana-cluster.png`: *Kubernetes / Compute Resources / Cluster* dashboard
The HPA watch log and load summary are saved automatically in `docs/proof/`.

## 5. Kafka

```bash
scripts/kafka-consume.sh             # every event so far
docker logs event-verifier --tail 30 # the consumer validating them
```

📸 `18-kafka-events.png`: WebsiteCreated (from the hook Job), DeploymentSucceeded and DeploymentRolledBack (from CI)
📸 `19-event-verifier.png`: the verifier's "OK …" lines

## 6. Save all text proof and commit it

```bash
make proof
git add docs/proof
git commit -m "Add proof of work"
git push
```

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| `make platform` stops at Traefik | `kubectl -n kube-system get pods`. Wait for `helm-install-traefik` to complete, then re-run `make platform` (it is safe to repeat). |
| Pods `ImagePullBackOff` after a CI deploy | The GHCR package is still private (step 3.2). |
| `curl: (6) Could not resolve host` | Run `make hosts`, or use `curl --resolve user1.example.com:443:127.0.0.1 …` |
| Port 80/443 already in use | Stop the other web server, then `k3d cluster delete yotta && make platform`. |
| HPA shows `<unknown>` targets | metrics-server needs about 1 minute after pods start. `kubectl top pods -n user1` should work first. |
| Grafana dashboard empty | Wait 1–2 scrape intervals, and check *Prometheus → Status → Targets* for `serviceMonitor/user1/...`. |
| No WebsiteCreated event | `kubectl -n user1 get jobs` / `kubectl -n user1 logs job/user1-event-<rev>`. Check that Kafka is up: `docker ps`. |
| Mac is slow | `docker stats`. Lower load with `scripts/load-test.sh user1 120s 10`. |
