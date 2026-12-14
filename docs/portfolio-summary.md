# Stock API Kubernetes Platform Lab

## Project overview

An end-to-end Kubernetes lab for deploying and operating the existing Stock API on a local MicroK8s cluster. Helm packages the workload, while Argo CD reconciles the application from Git. Prometheus, Grafana, and Alertmanager provide monitoring and alerting. GitHub Actions validates rendered manifests and uses Trivy to block high and critical Kubernetes misconfigurations.

This is a local Kubernetes project. It does not run on AWS, Azure, or another paid cloud provider.

## Architecture and stack

- **Kubernetes / MicroK8s:** local cluster for running the API and observability services.
- **Helm:** reusable chart for the API and optional PostgreSQL StatefulSet, configuration, secrets references, probes, resource limits, and persistent storage.
- **Argo CD:** root and child Applications keep the GitOps workload and observability stack synchronized with Git; self-healing was demonstrated by restoring a manually changed replica count.
- **Prometheus, Grafana, Alertmanager:** scrape API metrics, display request rate, p95 latency, and status codes, and send firing/resolved availability and 5xx alerts to Telegram.
- **GitHub Actions and Trivy:** lint and render Helm/Kustomize manifests, then fail CI on HIGH or CRITICAL Kubernetes misconfigurations. The JSON scan report is retained as a workflow artifact for 14 days.
- **Container hardening:** PostgreSQL uses a read-only root filesystem with explicit writable mounts for its data and runtime paths.

## Verified outcomes

- Argo CD root and workload Applications reached `Synced` and `Healthy`; a manual replica-count change was reconciled back to the Git-declared value.
- Prometheus and Alertmanager reached `1/1 Ready`, and both Prometheus and the Stock API were `UP` as scrape targets.
- A synthetic Alertmanager test alert arrived in the configured Telegram chat.
- The Trivy configuration scan passed in GitHub Actions after hardening the PostgreSQL container. The workflow passed for PR #8 and again on `main` after merge.

## CV-ready experience

**Stock API Kubernetes Platform Lab — DevOps / Platform Engineering Project**

- Deployed a containerized REST API to MicroK8s using Helm, with Kubernetes Services, health probes, resource limits, and persistent storage for PostgreSQL.
- Implemented GitOps delivery with Argo CD Applications, automated synchronization, and self-healing; verified recovery from configuration drift.
- Built an observability stack with Prometheus, Grafana, and Alertmanager, including API metrics dashboards and Telegram notifications for availability and elevated 5xx errors.
- Added GitHub Actions validation for rendered Helm and Kustomize manifests and a Trivy gate that blocks HIGH and CRITICAL Kubernetes misconfigurations.
- Hardened the PostgreSQL workload with a read-only root filesystem and dedicated writable data and runtime mounts.

**Technology:** Kubernetes, MicroK8s, Helm, Argo CD, Prometheus, Grafana, Alertmanager, GitHub Actions, Trivy, PostgreSQL, GitOps.

Repository: <https://github.com/Reyhanhad/stock-api-k8s>
