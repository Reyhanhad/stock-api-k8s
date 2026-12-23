# Stock API Kubernetes Lab

Deploy the existing Stock API and PostgreSQL to a local Kubernetes cluster with Helm. This project demonstrates workload orchestration, configuration and secret separation, persistent storage, health probes, resource limits, and repeatable releases. It is designed as a local learning lab; it does not require AWS or another paid cloud account.

## Architecture

```text
Browser / curl
      | kubectl port-forward
      v
ClusterIP Service -> API Deployment (1 local replica)
                           | DNS/service discovery
                           v
                    Headless Service -> PostgreSQL StatefulSet -> PVC
```

The API image is the existing GHCR build of [stock-api](https://github.com/Reyhanhad/stock-api). The Helm chart can run PostgreSQL with a persistent volume or connect to an existing PostgreSQL Service. A Kubernetes Secret supplies the database password. The chart never creates or prints the secret value.

## Stack and concepts

- **Kubernetes / MicroK8s:** runs and manages the workloads on the local machine.
- **Helm:** packages API, database, services, ConfigMap, PVC, and probes into a configurable release.
- **Deployment:** manages replaceable API pods and rolling updates.
- **StatefulSet + PVC:** keeps the database identity and data volume across pod restarts.
- **ClusterIP and headless Services:** expose the API inside the cluster and provide stable database DNS.
- **ConfigMap and Secret:** separate ordinary settings from the sensitive password.
- **Probes and resource requests/limits:** control readiness, restart unhealthy containers, and reserve/bound resources.
- **GitHub Actions:** checks chart syntax and renders manifests on pull requests and pushes.

## Prerequisites

- MicroK8s installed and running, with `dns`, `storage`, and `helm3` enabled.
- GitHub Container Registry access to pull the API image. If the image is public, no image pull secret is needed.
- `openssl` and `curl` on the workstation.

Check MicroK8s status:

```bash
microk8s status --wait-ready
```

If the required add-ons are not enabled, enable them once:

```bash
microk8s enable dns storage helm3
```

## Create the local secret and deploy

From the repository root:

```bash
bash scripts/k8s.sh secret
bash scripts/k8s.sh write-secret
bash scripts/k8s.sh lint
bash scripts/k8s.sh install
```

The password is generated in `.secrets/postgres-password` with owner-only permissions. `.secrets/` is ignored by Git. The script applies it as Secret `postgres-auth` in `stock-api-helm`; it does not put the secret in Helm values or chart templates. The local values file connects the API to the existing PostgreSQL service in `stock-api-lab`, so the lab does not create another database or PVC.

`write-secret` securely prompts for the `API_WRITE_KEY` generated in the `stock-api` repository's local `.env`. Paste it at the hidden prompt; the script stores it in `.secrets/api-write-key` with owner-only permissions and creates or updates Secret `stock-api-write-auth` in both `stock-api-helm` and `stock-api-gitops`. The key is not shown or committed. The Helm Deployment reads it into `API_WRITE_KEY` from the Secret. Re-running `write-secret` rotates the key and restarts any existing API Deployment in those namespaces.

Check deployment and logs:

```bash
bash scripts/k8s.sh status
bash scripts/k8s.sh logs
```

Confirm the API readiness probe passes and the Service has a ready endpoint:

```bash
bash scripts/k8s.sh smoke
```

## PostgreSQL backup and restore test

The local values enable a daily PostgreSQL logical backup at 02:00 WIB. A
Kubernetes CronJob runs `pg_dump` in PostgreSQL's custom archive format, checks
the archive with `pg_restore --list`, writes a SHA-256 checksum, and removes
backup files older than seven days. The backup password is read from Secret
`postgres-auth`; it is never placed in the manifest or logs.

Backups are stored on a separate 2 GiB PVC named `stock-api-backups` in the
`stock-api-helm` namespace. The database itself is the existing PostgreSQL
service in `stock-api-lab`, shared by the local and GitOps API deployments. The
backup volume is retained when the Helm release is uninstalled. Because this is
a local host-path volume, it protects against some database and pod failures,
but it does not protect against loss of the Kubernetes node or disk. Copy
backups to independent off-cluster storage before treating this as disaster
recovery.

Check the CronJob and run an immediate backup:

```bash
bash scripts/backup.sh status
bash scripts/backup.sh run
```

Verify the newest backup by restoring it into a temporary, isolated PostgreSQL
database. This does not modify the live database; the temporary Job and data
are removed automatically after one hour:

```bash
bash scripts/backup.sh restore-test
```

The restore check validates the checksum, restores the archive, then confirms
that the `products`, `stock_movements`, and database migration tables can be
read. The job log reports row counts without printing product names or secrets.

To exercise disaster recovery from the off-cluster copy, run:

```bash
bash scripts/backup.sh remote-restore-test
```

This creates an isolated Job that downloads the newest dump and checksum from
the configured S3-compatible bucket, verifies the checksum, restores the dump
into a temporary PostgreSQL instance, and checks the same tables. It requires
`backup.remote.enabled`, the deployed backup CronJob, and the configured remote
and PostgreSQL Secrets. You can pass a specific filename instead of `latest`.

### Optional off-cluster copy

The chart can also copy each verified archive and its SHA-256 file to an
S3-compatible object store. This is disabled by default. When enabled, the Job
runs the database dump first, uploads the new archive over HTTPS, downloads the
remote copy for an integrity check, then reports success. The database password
and object-store credentials are supplied through Kubernetes Secrets. Object
retention is not deleted by the chart; configure a lifecycle policy at the
provider if you want remote expiry. HTTPS encrypts data in transit; confirm the
provider's at-rest encryption policy before using the bucket for real backups.
For providers that support S3 server-side encryption, set
`backup.remote.serverSideEncryption: AES256`. Check the provider's storage and
download pricing: each upload is downloaded once for integrity verification.
Custom endpoints must use HTTPS. For a local-only S3 mock on a trusted lab
network, `backup.remote.allowInsecureEndpoint: true` permits an HTTP endpoint;
do not enable this option for a real object-storage provider.

Create a bucket and configure `backup.remote` in `values.local.yaml`:

```yaml
backup:
  remote:
    enabled: true
    provider: Other
    endpoint: https://s3.example.com
    region: your-region
    bucket: your-private-bucket
    prefix: stock-api/kirkarch
```

For AWS S3, set `provider: AWS`, use the region, and leave `endpoint` empty.
For another S3-compatible service, use the provider name and HTTPS endpoint it
documents; see the [rclone S3 backend options](https://rclone.org/s3/). Then
enter the bucket access key and secret key at the hidden prompt and deploy:

```bash
bash scripts/backup.sh remote-secret
bash scripts/k8s.sh install
```

The credentials are applied as Secret `stock-api-backup-remote`; the prompt
does not print them or retain them in the repository. Use a dedicated key
restricted to this bucket. Keep local/offsite retention in mind: remote objects
are retained until the provider lifecycle policy removes them.

If the local cluster is stopped or asleep at the scheduled time, Kubernetes
can start the latest missed backup when the controller comes back, for up to
seven days after the scheduled run. The schedule is daily at 02:00 WIB
(`Asia/Jakarta`); keeping MicroK8s running through that time gives the most
predictable backup timing.

In a cluster with a valid kubelet serving certificate, access the API from the workstation with port-forward:

```bash
microk8s kubectl -n stock-api-helm port-forward svc/stock-api 13000:3000
curl http://127.0.0.1:13000/health
curl http://127.0.0.1:13000/ready
```

If port-forward reports an x509 error about the node IP, the MicroK8s kubelet certificate does not match the node's current IP. The deployment can still be Ready; repair the node certificate/IP configuration before relying on port-forward.

## Configuration

Default chart values deploy PostgreSQL and use the cluster's default StorageClass. `values.local.yaml` reduces the API to one replica and uses the existing PostgreSQL service in `stock-api-lab`, avoiding extra database memory and disk use on the laptop. Edit image tag or resource limits in values, then run `bash scripts/k8s.sh install` to upgrade the release.

For another Kubernetes cluster, set `K8S_VALUES_FILE` to a values file matching its StorageClass, and create both the `postgres-auth` and `stock-api-write-auth` Secrets in the target namespace before installing. Never commit real credentials or kubeconfig files.

## Upgrade and rollback

Change the image tag in values, then:

```bash
bash scripts/k8s.sh install
microk8s helm3 history stock-api -n stock-api-helm
microk8s helm3 rollback stock-api 1 -n stock-api-helm
```

Helm rollback restores Kubernetes resources and image configuration. It does not roll back database contents or schema changes.

## Remove the lab

```bash
bash scripts/k8s.sh uninstall
```

The PVC is retained when the release is removed to protect database data. Remove the PVC only when you intentionally want to delete that data:

```bash
microk8s kubectl -n stock-api-lab delete pvc stock-api-postgresql-data
```

## CI

GitHub Actions runs `helm lint --strict`, renders the Helm configurations and Kustomize observability manifests, and checks the dashboard JSON and helper script on relevant pull requests and pushes to `main`. Trivy scans the rendered Kubernetes manifests and blocks HIGH or CRITICAL misconfigurations; its JSON report is retained as a workflow artifact for 14 days. The workflow needs no cloud credentials. Local cluster deployment and end-to-end API checks are performed on the workstation with the commands above.

## Kubernetes observability

The observability lab adds Prometheus, Alertmanager, Grafana, and kube-state-metrics to the existing MicroK8s GitOps deployment. Prometheus scrapes the Stock API's `/metrics` endpoint every 30 seconds; Grafana has a provisioned dashboard for request rate, p95 latency, response status codes, time since the last successful backup, and the latest backup Job result. Prometheus evaluates rules for an unavailable API scrape, a sustained 5xx rate above 5 percent, failed backup Jobs, and a backup CronJob without a successful run in the last 36 hours. Alerts go to Telegram through Alertmanager. kube-state-metrics is restricted to Job and CronJob objects in `stock-api-helm`; its separate Argo CD application applies a namespaced Role with only `list` and `watch` permissions.

The stack uses one replica of each service, ClusterIP-only access, a 7-day Prometheus retention window, and small persistent volumes. It adds no cloud resources or public ingress. Grafana's admin password is generated locally and stored in an ignored `.secrets/` directory; it is supplied to Kubernetes as a Secret and is not stored in Git. The Telegram bot token and chat ID are collected locally and stored in a Kubernetes Secret, never committed.

Before merging the GitOps Application change, prepare the namespace and password Secret from the repository root:

```bash
bash scripts/observability.sh secret
```

Create a Telegram bot and chat, then configure the credentials before merging the Alertmanager change:

```bash
bash scripts/observability.sh telegram-secret
```

The script prompts for the bot token without displaying it and asks for the chat ID. After the PR is merged, Argo CD creates the `stock-api-observability` Application and deploys the stack. Check status and open Grafana:

```bash
bash scripts/observability.sh status
bash scripts/observability.sh grafana 13000
```

Open `http://127.0.0.1:13000`, sign in as `admin`, and get the password in a second terminal with `bash scripts/observability.sh password`. The dashboard is under **Dashboards → Stock API → Stock API Overview**. The first metrics samples may take up to a minute to appear. Stop port-forward with `Ctrl+C` when finished. Prometheus can be viewed at `http://127.0.0.1:19090` with `bash scripts/observability.sh prometheus 19090`.

### Verified results

The local MicroK8s deployment was verified on December 15, 2026: Prometheus and Alertmanager were both `1/1 Ready`, the Prometheus and Stock API scrape targets were `UP`, and a synthetic alert sent through Alertmanager arrived in the configured Telegram chat. Prometheus uses the `Recreate` deployment strategy because its TSDB uses a single-writer persistent volume; this avoids starting a replacement process while the old process still holds the database lock.

![Stock API Grafana dashboard showing request rate, p95 latency, and response status codes](docs/screenshots/grafana-stock-api-dashboard.png)

![Prometheus targets showing Prometheus and Stock API endpoints as UP](docs/screenshots/prometheus-targets-up.png)

The cluster must have a default StorageClass that can provision the 2 GiB Prometheus and 1 GiB Grafana claims. Deleting the observability Application does not prune resources automatically; PVCs should be reviewed before any intentional cleanup.

## GitOps with Argo CD

The optional GitOps lab uses the existing Argo CD installation to continuously reconcile a second Stock API release. It runs in the separate `stock-api-gitops` namespace and connects to the PostgreSQL service in `stock-api-lab`. The existing Helm release in `stock-api-helm`, database, and the unrelated `poros-fe` Argo CD app are left alone.

The root Argo CD Application in `gitops/root/application.yaml` reads the Applications under `gitops/stock-api/` from this repository. The Stock API child Application reads the Helm chart and `helm/stock-api/values-gitops.yaml`; the observability child reads the Kustomize resources in `observability/`. Both create their target namespace and automatically sync Git changes. The root app manages the child Applications, so app configuration and workload configuration are tracked in Git. Self-healing is enabled so live changes to managed fields are corrected; automatic pruning is disabled to avoid deleting resources when a manifest is removed from Git. The database and Grafana passwords stay in Kubernetes Secrets and are never committed.

After the chart repository changes are pushed to GitHub, register the Application:

```bash
bash scripts/k8s.sh write-secret
bash scripts/gitops.sh bootstrap
bash scripts/gitops.sh status
```

`bootstrap` copies the existing local password and API write key files into the isolated namespace and applies the root Application once to the `argocd` namespace. The root app then creates or updates the child Application from Git, which manages the workload. The repository is public, so Argo CD does not need a Git credential. Check that both Applications are `Synced` and `Healthy`, and that the API pod is Ready in `stock-api-gitops`.

### Demonstrate drift correction

To demonstrate drift correction without stopping the API, scale its Deployment to two replicas manually:

```bash
bash scripts/gitops.sh drift-demo
watch -n 3 bash scripts/gitops.sh status
```

Argo CD should restore the Git-declared replica count of one on its next self-heal reconciliation. Stop `watch` with `Ctrl+C` after the Deployment returns to `1/1` and the Applications show `Synced` and `Healthy`.

**Latest lab result (December 14, 2026):** after the Deployment was manually scaled to two replicas, Argo CD self-healed it back to one. The root and workload Applications remained `Synced` and `Healthy`, and the single API pod was `Running` and Ready. This confirms that Git is the source of truth for the managed replica count.

To update the workload, change the chart or Application values in Git and push to `main`; Argo CD picks up the new revision and syncs it. The API deployment currently points at the existing database, so keep that service and its Secret valid while the GitOps release is running.

### CI to GitOps image promotion

After tests and security gates pass on a `main` build, the Stock API workflow publishes the image under its full commit SHA and opens a pull request in this repository to update `helm/stock-api/values-gitops.yaml`. The Helm validation workflow runs on that pull request. Review and merge it to let Argo CD deploy the new image. This keeps promotion reviewable and prevents an unverified or failed build from being deployed automatically.

To enable this integration, create a GitHub fine-grained personal access token limited to `Reyhanhad/stock-api-k8s`, with **Contents: Read and write** and **Pull requests: Read and write** permissions. Add it to the `Reyhanhad/stock-api` repository as the Actions secret `GITOPS_REPO_TOKEN`. Until that secret exists, Stock API builds remain successful and the GitOps update step is skipped. Never put the token in a file or commit it.

## Current verification status

The chart and workflow are validated by GitHub Actions. The local release connects to an existing PostgreSQL service; use the default chart values to deploy the complete API-plus-PostgreSQL stack into a fresh namespace.

For a concise architecture overview and verified outcomes, see [the portfolio summary](docs/portfolio-summary.md).
