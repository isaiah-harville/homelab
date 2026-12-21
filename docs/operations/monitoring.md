# Monitoring

`kube-prometheus-stack` supplies Prometheus, Alertmanager, Grafana,
kube-state-metrics, node-exporter, and the Kubernetes recording and alerting
rules. Loki stores logs, which Alloy ships.

## Storage and retention

- Prometheus keeps 15 days, capped at 18 GB, on a 25 GiB
  `longhorn-single` claim: one copy, no snapshots. Losing a node loses the
  history, which is fine for metrics.
- Alertmanager keeps five days of notification and silence state on a 5 GiB
  `longhorn-single` claim.
- Loki keeps 14 days of logs on a 10 GiB `longhorn-single` claim.
- Grafana uses the 10 GiB `kube-prometheus-stack-grafana-longhorn` claim.
  Provisioned dashboards load again on every deployment, so they don't depend
  on the Grafana database.

The Prometheus and Alertmanager claims are created by their StatefulSets.

## Access

Grafana has two routes:

- `grafana.int.harville.dev`, on the internal Traefik, gives anonymous
  read-only (Viewer) access. Its middleware strips the `X-authentik-*`
  headers, so a LAN client can't pose as an Authentik user, and sends
  `/login` to the dashboard list.
- `grafana.harville.dev`, on the public Traefik, sits behind the Authentik
  ForwardAuth middleware. Grafana's auth-proxy mode takes the user from
  `X-authentik-email` and creates the account on first visit. Every signed-in
  user gets the organization Admin role.

Grafana's login form is off. The chart-generated admin credential stays
internal: the dashboard sidecar uses it to call Grafana's provisioning API.
A NetworkPolicy admits port 3000 only from the two Traefik namespaces and
`monitoring`. Don't add a route to Grafana that skips Authentik and keeps the
identity headers.

## Dashboards

The chart's default dashboards are off. The Helm values add pinned
Grafana.com dashboards for what the Homelab set doesn't cover:

- Kubernetes global, namespace, and pod views: IDs 15757, 15758, and 15760.
- Traefik entrypoints, routers, services, response codes, and latency: ID 17346.

The **Homelab** folder holds the repository's own dashboards, from the JSON
files in `infrastructure/monitoring/kube-prometheus-stack/app/dashboards/`:
books, logs, node health, services, and storage health. An app can ship its
own dashboard as a ConfigMap labelled `grafana_dashboard: "1"` in any
namespace.

Both Traefik releases enable Prometheus ServiceMonitors and router labels.
Longhorn's HelmRelease supplies its ServiceMonitor.

Dashboard IDs and revisions are pinned in
`infrastructure/monitoring/kube-prometheus-stack/app/helmrelease.yaml`. Review a
dashboard before changing its revision. A newer Grafana.com revision is
external code and may change queries or required metrics.

## Alerts

Alertmanager emails every `warning` and `critical` alert, and again when it
resolves (routing and recipient are in the SOPS-encrypted
`alertmanager-config.sops.yaml`). Three kinds of rule feed it:

- **Metric rules:** `PrometheusRule` resources labelled
  `release: kube-prometheus-stack`, in any namespace. Cluster-wide ones are in
  `infrastructure/monitoring/kube-prometheus-stack/app/homelab-alerts.yaml`;
  app-specific ones live beside the app (for example
  `apps/media/books/app/monitoring.yaml`).
- **Uptime checks:** `blackbox-exporter` (`infrastructure/monitoring/blackbox-exporter`)
  fetches URLs for Prometheus. An app declares a `Probe` (prober
  `blackbox-exporter.monitoring.svc:9115`, module `http_2xx`, label
  `release: kube-prometheus-stack`) and alerts on `probe_success == 0`. Pair it
  with an `absent(probe_success{job="..."})` rule so a broken exporter cannot
  silence the alert.
- **Log rules:** Loki's ruler evaluates LogQL alert rules and sends them to
  Alertmanager. Put the rules in a ConfigMap labelled `loki_rule: "true"` in any
  namespace, with the rule file as a data key; Loki's sidecar loads it within a
  minute. Use these for failures that only appear in logs. Check what is loaded
  with:

  ```bash
  kubectl get --raw /api/v1/namespaces/monitoring/services/loki:3100/proxy/loki/api/v1/rules
  ```
