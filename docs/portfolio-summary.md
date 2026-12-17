# Stock API Kubernetes Platform Lab

## Project overview

An end-to-end Kubernetes lab for deploying and operating the existing Stock API on a local MicroK8s cluster. Helm packages the workload, while Argo CD reconciles the application from Git. Prometheus, Grafana, and Alertmanager provide monitoring and alerting. GitHub Actions validates rendered manifests and uses Trivy to block high and critical Kubernetes misconfigurations.

This is a local Kubernetes project. It does not run on AWS, Azure, or another paid cloud provider.

## Architecture and stack

- **Kubernetes / MicroK8s:** local cluster for running the API and observability services.
- **Helm:** reusable chart for the API and optional PostgreSQL StatefulSet, configuration, secrets references, probes, resource limits, and persistent storage.
- **Argo CD:** root and child Applications keep the GitOps workload and observability stack synchronized with Git; self-healing was demonstrated by restoring a manually changed replica count.
- **Prometheus, Grafana, Alertmanager:** scrape API metrics, display request rate, p95 latency, and status codes, and send firing/resolved availability and 5xx alerts to Telegram.
- **PostgreSQL backup and recovery:** a Kubernetes CronJob creates verified `pg_dump` archives, checksums them, and enforces seven-day retention; a separate temporary PostgreSQL Job restores a backup and checks the restored tables without changing the live database.
- **GitHub Actions and Trivy:** lint and render Helm/Kustomize manifests, then fail CI on HIGH or CRITICAL Kubernetes misconfigurations. The JSON scan report is retained as a workflow artifact for 14 days.
- **Container hardening:** PostgreSQL uses a read-only root filesystem with explicit writable mounts for its data and runtime paths.

## Verified outcomes

- Argo CD root and workload Applications reached `Synced` and `Healthy`; a manual replica-count change was reconciled back to the Git-declared value.
- Prometheus and Alertmanager reached `1/1 Ready`, and both Prometheus and the Stock API were `UP` as scrape targets.
- A synthetic Alertmanager test alert arrived in the configured Telegram chat.
- The database backup CronJob produced a checksum-verified archive, and a restore test recovered one product and three stock movement records into an isolated database.
- The Trivy configuration scan passed in GitHub Actions after hardening the PostgreSQL container. The workflow passed for PR #8 and again on `main` after merge.

The backup volume is a local host-path PVC, so recovery from node or disk loss still requires copying archives to off-cluster storage.

Repository: <https://github.com/Reyhanhad/stock-api-k8s>
