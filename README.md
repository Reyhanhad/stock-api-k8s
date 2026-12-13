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
bash scripts/k8s.sh lint
bash scripts/k8s.sh install
```

The password is generated in `.secrets/postgres-password` with owner-only permissions. `.secrets/` is ignored by Git. The script applies it as Secret `postgres-auth` in `stock-api-helm`; it does not put the secret in Helm values or chart templates. The local values file connects the API to the existing PostgreSQL service in `stock-api-lab`, so the lab does not create another database or PVC.

Check deployment and logs:

```bash
bash scripts/k8s.sh status
bash scripts/k8s.sh logs
```

Confirm the API readiness probe passes and the Service has a ready endpoint:

```bash
bash scripts/k8s.sh smoke
```

In a cluster with a valid kubelet serving certificate, access the API from the workstation with port-forward:

```bash
microk8s kubectl -n stock-api-helm port-forward svc/stock-api 13000:3000
curl http://127.0.0.1:13000/health
curl http://127.0.0.1:13000/ready
```

If port-forward reports an x509 error about the node IP, the MicroK8s kubelet certificate does not match the node's current IP. The deployment can still be Ready; repair the node certificate/IP configuration before relying on port-forward.

## Configuration

Default chart values deploy PostgreSQL and use the cluster's default StorageClass. `values.local.yaml` reduces the API to one replica and uses the existing PostgreSQL service in `stock-api-lab`, avoiding extra database memory and disk use on the laptop. Edit image tag or resource limits in values, then run `bash scripts/k8s.sh install` to upgrade the release.

For another Kubernetes cluster, set `K8S_VALUES_FILE` to a values file matching its StorageClass, and create the `postgres-auth` Secret in the target namespace before installing. Never commit real credentials or kubeconfig files.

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

GitHub Actions runs `helm lint --strict` and renders both default and local manifests on relevant pull requests and pushes to `main`. It needs no cloud credentials. Local cluster deployment and end-to-end API checks are performed on the workstation with the commands above.

## Current verification status

The chart and workflow are validated by GitHub Actions. The local release connects to an existing PostgreSQL service; use the default chart values to deploy the complete API-plus-PostgreSQL stack into a fresh namespace.
