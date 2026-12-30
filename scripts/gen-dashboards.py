#!/usr/bin/env python3
"""Generate the CRMS Grafana dashboards (WP-04 step 4) as ConfigMaps for the Grafana sidecar.

    python3 scripts/gen-dashboards.py          # (re)write gitops/platform/monitoring/dashboard-*.yaml
    python3 scripts/gen-dashboards.py --check  # fail if the committed files differ (scripts/validate.sh)

Edit THIS file, not the generated YAML. The home page (dashboard-home.yaml) is hand-written.
Every dashboard has the tag "crms", so the links bar on each page lists all of them.
Metric sources: kube-state-metrics, cAdvisor, Argo CD, Karpenter (prices = AWS list price estimate),
the CloudWatch exporter (aws_* - 5-minute CloudWatch sums, a few minutes late) and the status
recording rules crms:service_* (kube-prometheus-stack values.yaml, group crms-platform.status).
"""
# RECONSTRUCTED: long lines were cut off at the right edge of the photos. "# R: <text>" at the end of a line means:
# everything after <text> on that line was not visible and was written to fit.
import json
import pathlib
import sys

OUT = pathlib.Path(__file__).resolve().parent.parent / "gitops/platform/monitoring"
DS = {"type": "prometheus", "uid": "prometheus"}
APPS = "sample-users|sample-store|onboarding|workspaces|sample-gateway|sample-curator"
# Target group -> app (namespace) of the route, for ALB metrics (CloudWatch only knows target group ids).
TG_APP = ('label_replace({expr}, "target_group", "$1", "dimension_TargetGroup", "(.+)")'
          ' * on (target_group) group_left (exported_namespace) max by (target_group, exported_namespace) (aws_target_group_info)')
TG = 'dimension_TargetGroup!="",dimension_AvailabilityZone=""'
GP3_PER_GIB_MONTH = 0.08  # us-east-1 list price
HOURS_PER_MONTH = 730
STATUS_MAP = [{"type": "value", "options": {
    "0": {"text": "Working", "color": "green", "index": 0},
    "1": {"text": "Partly working", "color": "orange", "index": 1},
    "2": {"text": "Not working", "color": "red", "index": 2}}},
    {"type": "special", "options": {"match": "null", "result": {"text": "\u2013", "color": "transparent", "index": 3}}}]


class Board:
    def __init__(self, uid, title, intro, variables=None, refresh="1m", time_from="now-6h"):
        self.uid, self.title, self.intro = uid, title, intro
        self.variables, self.refresh, self.time_from = variables or [], refresh, time_from
        self.panels, self.x, self.y, self.row_h = [], 0, 0, 0
        self.text(intro, h=3)

    def _place(self, p, w, h):
        if self.x + w > 24:
            self.x, self.y, self.row_h = 0, self.y + self.row_h, 0
        p["id"] = len(self.panels) + 1
        p["gridPos"] = {"x": self.x, "y": self.y, "w": w, "h": h}
        self.x += w
        self.row_h = max(self.row_h, h)
        self.panels.append(p)

    def newline(self):
        if self.x:
            self.x, self.y, self.row_h = 0, self.y + self.row_h, 0

    def section(self, title):
        self.newline()
        self._place({"type": "row", "title": title, "collapsed": False, "panels": []}, 24, 1)
        self.newline()

    def text(self, md, w=24, h=3):
        self._place({"type": "text", "title": "", "options": {"mode": "markdown", "content": md}}, w, h)

    @staticmethod
    def _targets(queries, instant=False, fmt=None):
        out = []
        for i, q in enumerate(queries):
            expr, legend = (q if isinstance(q, tuple) else (q, ""))
            # RECONSTRUCTED: original lines 66-71 (the rest of this function) were not photographed
            t = {"refId": chr(65 + i), "datasource": DS, "expr": expr, "legendFormat": legend or "__auto",
                 "instant": instant, "range": not instant}
            if fmt:
                t["format"] = fmt
            out.append(t)
        return out

    def stat(self, title, expr, desc, unit="short", w=4, h=4, thresholds=None, decimals=None, mappings=None):
        d = {"unit": unit, "mappings": mappings or [],
             "thresholds": {"mode": "absolute", "steps": thresholds or [{"color": "blue", "value": None}]}}
        if decimals is not None:
            d["decimals"] = decimals
        self._place({"type": "stat", "title": title, "description": desc, "datasource": DS,
                     "targets": self._targets([expr], instant=True),
                     "options": {"reduceOptions": {"calcs": ["lastNotNull"], "fields": "", "values": False},
                                 "colorMode": "background", "graphMode": "none", "textMode": "value"},
                     "fieldConfig": {"defaults": d, "overrides": []}}, w, h)

    def series(self, title, queries, desc, unit="short", w=12, h=8, stack=False, min0=True):
        custom = {"drawStyle": "line", "lineWidth": 1, "fillOpacity": 10, "showPoints": "never",
                  "spanNulls": True, "stacking": {"mode": "normal" if stack else "none", "group": "A"}}
        d = {"unit": unit, "custom": custom}
        if min0:
            d["min"] = 0
        self._place({"type": "timeseries", "title": title, "description": desc, "datasource": DS,
                     "targets": self._targets(queries),
                     "options": {"legend": {"displayMode": "table", "placement": "right", "calcs": ["lastNotNull", "max"]},
                                 "tooltip": {"mode": "multi", "sort": "desc"}},
                     "fieldConfig": {"defaults": d, "overrides": []}}, w, h)

    def table(self, title, queries, desc, rename, w=24, h=8, hide=(), overrides=None, unit=None):
        """Instant table; one query per column, joined on the label columns."""
        tr = [{"id": "merge", "options": {}},
              {"id": "organize", "options": {"excludeByName": {"Time": True, **{k: True for k in hide}},
                                             "renameByName": rename}}]
        d = {"custom": {"align": "auto"}}
        if unit:
            d["unit"] = unit
        self._place({"type": "table", "title": title, "description": desc, "datasource": DS,
                     "targets": self._targets(queries, instant=True, fmt="table"), "transformations": tr,
                     "options": {"showHeader": True, "cellHeight": "sm"},
                     "fieldConfig": {"defaults": d, "overrides": overrides or []}}, w, h)

    def json(self):
        return {"uid": self.uid, "title": self.title, "tags": ["crms"], "editable": False,
                "schemaVersion": 39, "refresh": self.refresh, "time": {"from": self.time_from, "to": "now"},
                "links": [{"type": "dashboards", "tags": ["crms"], "asDropdown": False, "title": "CRMS dashboards",
                           "includeVars": False, "keepTime": True}],
                "templating": {"list": self.variables}, "panels": self.panels}


def col(name, unit=None, mappings=None, color=False, decimals=None):
    props = []
    if unit:
        props.append({"id": "unit", "value": unit})
    if decimals is not None:
        props.append({"id": "decimals", "value": decimals})
    if mappings:
        props.append({"id": "mappings", "value": mappings})
    if color:
        props.append({"id": "custom.cellOptions", "value": {"type": "color-background"}})
    return {"matcher": {"id": "byName", "options": name}, "properties": props}


GOOD_LOW = [{"color": "green", "value": None}, {"color": "red", "value": 1}]
WARN_LOW = [{"color": "green", "value": None}, {"color": "orange", "value": 1}]


# ---------------------------------------------------------------- Platform overview
def overview():
    b = Board("crms-overview", "CRMS \u2014 platform overview",
              "**Is the platform healthy?** Top: what users see (the same status as "
              "[status.platform.example.internal](https://status.platform.example.internal)). Below: the cluster, deployments and cost. "  # R: deployments and co
              "Details: the other *CRMS* dashboards in the links bar.")
    b.table("Apps as users see them", [
        (f'crms:service_status{{namespace=~"{APPS}"}}', ""),
        (f'crms:service_signal{{namespace=~"{APPS}"}} > 0', "")],
        "Worst signal per app. 'Why' lists the signals that are not fine (see the status rules in kube-prometheus-stack values.yaml).",  # R: values.yaml)
        {"namespace": "App", "Value #A": "Status", "signal": "Why", "Value #B": "Signal level"},
        h=7, w=24, hide=("__name__",),
        overrides=[col("Status", mappings=STATUS_MAP, color=True), col("Signal level", mappings=STATUS_MAP, color=True)])
    b.stat("Active alerts", 'count(ALERTS{alertstate="firing",alertname!~"Watchdog|InfoInhibitor"}) or vector(0)',
           "Alerts firing now. The list is on the home page.", w=4, thresholds=WARN_LOW)
    b.stat("Machines not ready", 'count(kube_node_status_condition{condition="Ready",status="true"} == 0) or vector(0)',
           "Cluster machines (nodes) that stopped working.", w=4, thresholds=GOOD_LOW)
    b.stat("Machines", 'count(kube_node_info)', "Cluster machines (nodes) running now. Karpenter adds and removes them as needed.",
           w=4)  # R: as needed.",
    b.stat("Deployments with problems", 'count(argocd_app_info{health_status!="Healthy"}) or vector(0)',
           "Argo CD apps that are not Healthy (Degraded, Progressing, Missing...).", w=4, thresholds=WARN_LOW)
    b.stat("Deployments not in sync with Git", 'count(argocd_app_info{sync_status!="Synced"}) or vector(0)',
           "Argo CD apps whose live state differs from Git (OutOfSync). kyverno has been OutOfSync since before WP-04.",
           w=4, thresholds=WARN_LOW)
    b.stat("Certificate: days left", 'min(aws_certificatemanager_days_to_expiry_minimum)',
           "Days until the first ACM certificate expires (includes the unused legacy one). Alert at < 30.", unit="suffix: days", w=4,
           thresholds=[{"color": "red", "value": None}, {"color": "orange", "value": 30}, {"color": "green", "value": 60}])
    b.newline()
    b.section("Cluster")
    b.series("CPU: used vs reserved vs available", [
        ('sum(rate(container_cpu_usage_seconds_total{container!="",image!=""}[5m]))', "used"),
        ('sum(kube_pod_container_resource_requests{resource="cpu"})', "reserved (requests)"),
        ('sum(kube_node_status_allocatable{resource="cpu"})', "available")],
        "Cores. 'Reserved' drives how many machines Karpenter starts.")
    b.series("Memory: used vs reserved vs available", [
        ('sum(container_memory_working_set_bytes{container!="",image!=""})', "used"),
        ('sum(kube_pod_container_resource_requests{resource="memory"})', "reserved (requests)"),
        ('sum(kube_node_status_allocatable{resource="memory"})', "available")], "", unit="bytes")
    b.series("Pods not running", [('sum by (phase) (kube_pod_status_phase{phase=~"Pending|Failed|Unknown"} == 1)', "{{phase}}")],
             "Pending = waiting for a machine or blocked; Failed = stopped with an error (finished workspaces are 'Succeeded', not shown).")  # R: not s
    b.series("Container restarts (per hour)", [('sum by (namespace) (increase(kube_pod_container_status_restarts_total[1h])) > 0', "{{namespace}}")],  # R: > 0', "
             "Restarts usually mean a crash. CrashLoop alerts fire when it keeps happening.")
    b.section("Cost (AWS list prices, estimate)")
    b.stat("Machines now ($/hour)",
           'sum(karpenter_nodepools_cost_total) + (sum(count by (instance_type, zone) (karpenter_nodes_allocatable{managed="false",resource_type="cpu"})'  # R: managed="false",r
           ' * on (instance_type, zone) group_left () max by (instance_type, zone) (karpenter_cloudprovider_instance_type_offering_price_estimate{capacity_type="on-demand"})) or vector(0))',  # R: offering_p
           "EC2 on-demand list price of all machines now (Karpenter pools + the fixed system nodes). Without EKS fee, storage, load balancer.",  # R: storage, load
           unit="currencyUSD", w=6, decimals=2)
    b.stat("Machines per month at this rate ($)",
           f'(sum(karpenter_nodepools_cost_total) + (sum(count by (instance_type, zone) (karpenter_nodes_allocatable{{managed="false",resource_type="cpu"}})'  # R: managed="false
           f' * on (instance_type, zone) group_left () max by (instance_type, zone) (karpenter_cloudprovider_instance_type_offering_price_estimate{{capacity_type="on-demand"}})) or vector(0))) * {HOURS_PER_MONTH}',  # R: offering_
           "The hourly figure x 730 hours.", unit="currencyUSD", w=6, decimals=0)
    b.series("Machine cost per pool ($/hour)", [('sum by (nodepool) (karpenter_nodepools_cost_total)', "{{nodepool}}")],
             "Karpenter pools only (the 2 system nodes are fixed).", unit="currencyUSD", stack=True)
    b.section("Deployments (Argo CD)")
    b.table("Apps that are not Healthy or not Synced",
            [('max by (name, project, health_status, sync_status) (argocd_app_info{health_status!="Healthy"} or argocd_app_info{sync_status!="Synced"})', "")],  # R: argocd_app_info{sync
            "Empty = all good.", {"name": "Argo CD app", "project": "Project", "health_status": "Health", "sync_status": "Sync"},
            hide=("Value",), h=7)
    return b


# ---------------------------------------------------------------- Tenants
def tenants():
    var = [{"name": "tenant", "label": "Tenant", "type": "query", "datasource": DS, "refresh": 2,
            "query": {"query": 'label_values(argocd_app_info{name=~".+-app"}, dest_namespace)', "refId": "tenant"},
            "definition": 'label_values(argocd_app_info{name=~".+-app"}, dest_namespace)',
            "multi": True, "includeAll": True, "current": {"text": "All", "value": "$__all"}, "sort": 1}]
    b = Board("crms-tenants", "CRMS \u2014 tenants",
              "**One tenant = one app team's namespace** (from `gitops/tenants/<name>/tenant.yaml`). Pick tenants at the top. "
              "Quota = the CPU / memory / pod limit the platform gives each tenant.", variables=var)
    ns = 'namespace=~"$tenant"'
    b.table("Overview", [
        (f'max by (namespace) (label_replace(argocd_app_info{{name=~".+-app",dest_namespace=~"$tenant"}}, "namespace", "$1", "dest_namespace", "(.+)"))', ""),  # R: "$1", "dest_n
        (f'crms:service_status{{{ns}}}', ""),
        (f'sum by (namespace) (kube_pod_status_phase{{{ns},phase="Running"}})', ""),
        (f'sum by (namespace) (increase(kube_pod_container_status_restarts_total{{{ns}}}[24h]))', ""),
        (f'sum by (namespace) (kube_resourcequota{{{ns},resource="requests.cpu",type="used"}}) / sum by (namespace) (kube_resourcequota{{{ns},resource="requests.cpu",type="hard"}})', ""),  # R: (kube_resourceq
        (f'sum by (namespace) (kube_resourcequota{{{ns},resource="requests.memory",type="used"}}) / sum by (namespace) (kube_resourcequota{{{ns},resource="requests.memory",type="hard"}})', ""),  # R: (kube_resourc
        (f'sum by (namespace) (kube_persistentvolumeclaim_resource_requests_storage_bytes{{{ns}}})', "")],
        "Status = what users see (for user-facing apps). Quota used = reserved / allowed.",
        {"namespace": "Tenant", "Value #B": "Status", "Value #C": "Pods running", "Value #D": "Restarts (24 h)",
         "Value #E": "CPU quota used", "Value #F": "Memory quota used", "Value #G": "Disk (requested)"},
        hide=("Value #A",), h=12,
        overrides=[col("Status", mappings=STATUS_MAP, color=True), col("CPU quota used", unit="percentunit"),
                   col("Memory quota used", unit="percentunit"), col("Disk (requested)", unit="bytes"),
                   col("Restarts (24 h)", decimals=0)])
    b.series("CPU used (cores)", [(f'sum by (namespace) (rate(container_cpu_usage_seconds_total{{{ns},container!="",image!=""}}[5m]))', "{{namespace}}")], "")  # R: [5m])
    b.series("Memory used", [(f'sum by (namespace) (container_memory_working_set_bytes{{{ns},container!="",image!=""}})', "{{namespace}}")], "", unit="bytes")  # R: "{{namespa
    b.series("Load balancer requests (per 5 min)",
             [('sum by (namespace) (label_replace(' + TG_APP.format(expr=f"sum by (dimension_TargetGroup) (aws_applicationelb_request_count_sum{{{TG}}})")  # R: aws_applicationelb_reques
               + f', "namespace", "$1", "exported_namespace", "(.+)")) and on (namespace) kube_namespace_status_phase{{{ns},phase="Active"}}', "{{namespace}}")],  # R: phase="A
             "Requests through the shared load balancer to each tenant with a web address (CloudWatch, 5-minute sums).")
    b.series("Restarts (per hour)", [(f'sum by (namespace, pod) (increase(kube_pod_container_status_restarts_total{{{ns}}}[1h])) > 0', "{{namespace}}/{{pod}}")], "")  # R: [1h])) > 0
    return b


# ---------------------------------------------------------------- ALB
def alb():
    b = Board("crms-alb", "CRMS \u2014 load balancer (ALB)",
              "**The shared load balancer** in front of every web address (example.internal, *.example.internal, *.platform.example.internal). "  # R: *.platform.example.
              "Numbers come from CloudWatch: 5-minute sums, a few minutes late. 'Copies' = the app's pods registered behind the address.",  # R: behind the addr
              time_from="now-24h")
    lb = 'dimension_TargetGroup="",dimension_AvailabilityZone=""'
    b.stat("Requests (last 5 min)", f'sum(aws_applicationelb_request_count_sum{{{lb}}})', "All requests through the ALB.", w=6)
    b.stat("Failed by the load balancer (5xx, last 5 min)", f'sum(aws_applicationelb_httpcode_elb_5_xx_count_sum{{{lb}}}) or vector(0)',  # R: or vector(
           "502/503/504 produced by the ALB itself (no healthy copy, timeout).", w=6, thresholds=WARN_LOW)
    b.stat("Failed by the apps (5xx, last 5 min)", f'sum(aws_applicationelb_httpcode_target_5_xx_count_sum{{{lb}}}) or vector(0)',
           "Server errors returned by the apps.", w=6, thresholds=WARN_LOW)
    b.stat("Addresses with no healthy copy", f'count(min by (dimension_TargetGroup) (aws_applicationelb_healthy_host_count_minimum{{{TG}}}) == 0) or vector(0)',  # R: count_minimum{{
           "Target groups with 0 healthy targets = the app cannot be reached.", w=6, thresholds=GOOD_LOW)
    req = f"sum by (dimension_TargetGroup) (aws_applicationelb_request_count_sum{{{TG}}})"
    err = f"sum by (dimension_TargetGroup) (aws_applicationelb_httpcode_target_5_xx_count_sum{{{TG}}})"
    b.series("Requests per app (per 5 min)", [(TG_APP.format(expr=req), "{{exported_namespace}}")], "", stack=True)
    b.series("Server errors per app (per 5 min)", [(TG_APP.format(expr=err), "{{exported_namespace}}")], "5xx answers from the app.")  # R: from the app."
    b.series("Error rate per app", [(TG_APP.format(expr=f"({err} / {req})"), "{{exported_namespace}}")],
             "Share of requests with a server error. The status page turns amber above 2 % (with >= 20 requests).", unit="percentunit")  # R: unit="percentuni
    b.series("Load balancer errors (ALB 5xx) and total error rate", [
        (f'sum(aws_applicationelb_httpcode_elb_5_xx_count_sum{{{lb}}})', "ALB 5xx"),
        (f'(sum(aws_applicationelb_httpcode_elb_5_xx_count_sum{{{lb}}}) + sum(aws_applicationelb_httpcode_target_5_xx_count_sum{{{lb}}})) / sum(aws_applicationelb_request_count_sum{{{lb}}}) * 100', "all 5xx (% of requests)")],  # R: target_5_xx_count_sum{{{lb
        "The alert CrmsAlb5xxHigh fires above 2 % for 10 minutes (with > 50 requests).")
    b.table("Copies behind each address (now)", [
        (TG_APP.format(expr=f"min by (dimension_TargetGroup) (aws_applicationelb_healthy_host_count_minimum{{{TG}}})"), ""),
        (TG_APP.format(expr=f"max by (dimension_TargetGroup) (aws_applicationelb_un_healthy_host_count_maximum{{{TG}}})"), "")],
        "Healthy = answers its health check. Unhealthy > 0 for 10 min turns the app amber on the status page.",
        {"exported_namespace": "App", "Value #A": "Healthy copies", "Value #B": "Unhealthy copies", "target_group": "Target group"},
        hide=("dimension_TargetGroup",), h=9,
        overrides=[col("Healthy copies", decimals=0), col("Unhealthy copies", decimals=0)])
    return b


# ---------------------------------------------------------------- Aurora
def aurora():
    b = Board("crms-aurora", "CRMS \u2014 database (Aurora)",
              "**Aurora Serverless v2 (PostgreSQL)** `sample-catalogue-audit`: the App Store's audit log. It grows and shrinks in "
              "*ACUs* (1 ACU = about 2 GB memory + matching CPU). At the maximum it cannot grow further and gets slow. "
              "CloudWatch data, a few minutes late.", time_from="now-24h")
    cl = 'dimension_DBClusterIdentifier!=""'
    b.stat("Capacity now (ACU)", f'max(aws_rds_serverless_database_capacity_average{{{cl}}})', "Current size.", w=6, decimals=1)
    b.stat("Capacity used (% of max)", f'max(aws_rds_acuutilization_maximum{{{cl}}})', "Alert CrmsAuroraAtMaxCapacity at > 95 %.",
           unit="percent", w=6, thresholds=[{"color": "green", "value": None}, {"color": "orange", "value": 80}, {"color": "red", "value": 95}])  # R: {"color": "red", "v
    b.stat("Connections", f'max(aws_rds_database_connections_maximum{{{cl}}})', "Open database connections (max over 5 min).", w=6)
    b.stat("Data from CloudWatch", 'max(up{job="cloudwatch-exporter"})', "If this is red, the numbers here are not updated.",
           w=6, mappings=[{"type": "value", "options": {"0": {"text": "Missing", "color": "red"}, "1": {"text": "OK", "color": "green"}}}])  # R: "color": "gree
    b.series("Capacity (ACU)", [(f'max by (dimension_DBClusterIdentifier) (aws_rds_serverless_database_capacity_average{{{cl}}})', "{{dimension_DBClusterIdentifier}}")], "")  # R: {{{cl}}})', "
    b.series("Capacity used (% of max)", [(f'max by (dimension_DBClusterIdentifier) (aws_rds_acuutilization_maximum{{{cl}}})', "{{dimension_DBClusterIdentifier}}")], "", unit="percent")  # R: "{{di
    b.series("Connections", [(f'max by (dimension_DBClusterIdentifier) (aws_rds_database_connections_maximum{{{cl}}})', "{{dimension_DBClusterIdentifier}}")], "")  # R: "{{dimension
    b.series("App Store pods (the database's only user)", [
        ('sum(kube_pod_status_ready{namespace="sample-store",condition="true"})', "ready pods"),
        ('sum(increase(kube_pod_container_status_restarts_total{namespace="sample-store"}[1h]))', "restarts / hour")], "")
    return b


# ---------------------------------------------------------------- Model gateway
def model_gateway():
    mg = 'namespace="sample-gateway"'
    b = Board("crms-sample-gateway", "CRMS \u2014 model gateway (AI assistant)",
              "**The model gateway** holds the Azure AI Foundry key and forwards the AI calls from 'Publish your app' and the cloud workspaces. "  # R: and the cloud
              "Counts come from its log lines via CloudWatch (5-minute sums, a few minutes late). "
              "**Key rejected > 0** = AI help is down: run `crms-app-catalogue/deploy/eks/rotate-foundry-key.sh` (README U14).",
              time_from="now-24h")
    b.stat("AI calls (last 5 min)", 'sum(aws_crms_modelgateway_upstream_requests_sum) or vector(0)', "Model calls forwarded to Azure AI Foundry.", w=6)  # R: forwarded to Azure
    b.stat("Server errors (last 5 min)", 'sum(aws_crms_modelgateway_upstream_server_errors_sum) or vector(0)',
           "Foundry answered 5xx or did not answer. Alert at > 5 in 10 minutes.", w=6,
           thresholds=[{"color": "green", "value": None}, {"color": "orange", "value": 1}, {"color": "red", "value": 6}])
    b.stat("Key rejected (last 10 min)", 'max(max_over_time(aws_crms_modelgateway_foundry_auth_rejected_sum[10m])) or vector(0)',
           "401/403 from Foundry: the key is wrong or rotated. Critical alert.", w=6, thresholds=GOOD_LOW)
    b.stat("Gateway copies ready", f'sum(kube_pod_status_ready{{{mg},condition="true"}})', "Running, ready pods.", w=6,
           thresholds=[{"color": "red", "value": None}, {"color": "orange", "value": 1}, {"color": "green", "value": 2}])
    b.series("AI calls and errors (per 5 min)", [
        ('sum(aws_crms_modelgateway_upstream_requests_sum)', "calls"),
        ('sum(aws_crms_modelgateway_upstream_server_errors_sum)', "server errors"),
        ('sum(aws_crms_modelgateway_foundry_auth_rejected_sum)', "key rejected")], "", w=24)
    b.series("Error share", [('sum(aws_crms_modelgateway_upstream_server_errors_sum) / sum(aws_crms_modelgateway_upstream_requests_sum)', "errors / calls")],  # R: upstream_requests_s
             "", unit="percentunit")
    b.series("Gateway CPU", [
        (f'sum by (pod) (rate(container_cpu_usage_seconds_total{{{mg},container!="",image!=""}}[5m]))', "CPU {{pod}}")], "Cores.")
    b.series("Gateway memory", [(f'sum by (pod) (container_memory_working_set_bytes{{{mg},container!="",image!=""}})', "{{pod}}")], "", unit="bytes")  # R: "{{pod}}")],
    b.series("Gateway restarts (per hour)", [(f'sum by (pod) (increase(kube_pod_container_status_restarts_total{{{mg}}}[1h]))', "{{pod}}")], "")  # R: "{{p
    return b


# ---------------------------------------------------------------- Workspaces
def workspaces():
    ws = 'namespace="workspaces",pod=~"ws-.+"'
    pool = 'nodepool="tenant-workspaces"'
    running = f'(sum(kube_pod_status_phase{{{ws},phase="Running"}}) or vector(0))'
    b = Board("crms-workspaces", "CRMS \u2014 cloud workspaces (cost and idle)",
              "**Cloud workspaces** = one browser coding space per user (pod `ws-<id>` + a 10 GiB disk that keeps the files). "
              "They run on their own machines (Karpenter pool `tenant-workspaces`). A workspace stops itself after 60 minutes without use "  # R: 60 minutes withou
              "(files kept). **Idle cost** = machines running while nobody has a workspace open. Prices = AWS list price estimate.",
              time_from="now-7d", refresh="5m")
    b.stat("Workspaces open now", running, "Running user workspaces.", w=4)
    b.stat("Saved workspaces (disks)", f'count(kube_persistentvolumeclaim_info{{namespace="workspaces"}}) or vector(0)',
           "Users with a saved workspace (their files are kept on a disk).", w=4)
    b.stat("Workspace machines now", f'count(karpenter_nodes_allocatable{{{pool},resource_type="cpu"}}) or vector(0)',
           "Machines in the workspace pool. The spawner (which starts workspaces) also runs here, so there is usually at least one.", w=4)  # R: at least one."
    b.stat("Machines now ($/hour)", f'sum(karpenter_nodepools_cost_total{{{pool}}}) or vector(0)', "", unit="currencyUSD", w=4, decimals=2)  # R: w=4, deci
    b.stat("Disks per month ($)", f'(sum(kube_persistentvolumeclaim_resource_requests_storage_bytes{{namespace="workspaces"}}) or vector(0)) / 1024^3 * {GP3_PER_GIB_MONTH}',  # R: or ve
           f"Saved workspace disks x ${GP3_PER_GIB_MONTH}/GiB-month (gp3).", unit="currencyUSD", w=4, decimals=2)
    b.stat("Idle machine cost, last 7 days ($)",
           f'sum_over_time((sum(karpenter_nodepools_cost_total{{{pool}}}) * ({running} == bool 0))[7d:5m]) * 5 / 60',
           "What the workspace machines cost while no workspace was open (5-minute steps).", unit="currencyUSD", w=4, decimals=2,
           thresholds=[{"color": "green", "value": None}, {"color": "orange", "value": 10}, {"color": "red", "value": 50}])
    b.series("Open workspaces vs machines", [
        (running, "workspaces open"),
        (f'count(karpenter_nodes_allocatable{{{pool},resource_type="cpu"}}) or vector(0)', "machines")], "")
    b.series("Workspace machine cost ($/hour)", [
        (f'sum(karpenter_nodepools_cost_total{{{pool}}})', "all"),
        (f'sum(karpenter_nodepools_cost_total{{{pool}}}) * ({running} == bool 0)', "idle (no workspace open)")],
        "", unit="currencyUSD")
    b.table("Open workspaces", [
        (f'sum by (pod) (rate(container_cpu_usage_seconds_total{{{ws},container="ide"}}[5m]))', ""),
        (f'sum by (pod) (container_memory_working_set_bytes{{{ws},container="ide"}})', ""),
        (f'max by (pod) (time() - kube_pod_start_time{{{ws}}}) and on (pod) (kube_pod_status_phase{{{ws},phase="Running"}} == 1)', ""),  # R: == 1)', "
        (f'avg_over_time((sum by (pod) (rate(container_cpu_usage_seconds_total{{{ws},container="ide"}}[5m])))[30m:1m]) < bool 0.01', "")],  # R: < bool 0.01',
        "One row per open workspace (no names: the owner is only known to the portal). 'Quiet' = almost no CPU for 30 minutes; it stops by itself after 60.",  # R: 30 minutes; it st
        {"pod": "Workspace", "Value #A": "CPU (cores)", "Value #B": "Memory", "Value #C": "Open for", "Value #D": "Quiet 30 min"},
        h=8, overrides=[col("Memory", unit="bytes"), col("Open for", unit="s"), col("CPU (cores)", decimals=3),
                        col("Quiet 30 min", mappings=[{"type": "value", "options": {"0": {"text": "no"}, "1": {"text": "yes", "color": "orange"}}}], color=True)])  # R: "text": "yes", "color
    b.series("Workspaces stopped (files kept)", [(f'sum(kube_pod_status_phase{{{ws},phase="Succeeded"}}) or vector(0)', "stopped")],
             "Ended workspaces whose pod is still listed (idle stop or 12-hour limit). The user restarts them from the portal.")
    # WP-28g: GitHub Copilot + "merge on GitHub starts the checks". Counts from the portal's log lines (CloudWatch metric
    # filters, terraform/platform/observability.tf, namespace CRMS/Onboarding): no names, no logins.
    ob = lambda m: f'sum(aws_crms_onboarding_{m}_sum)'  # noqa: E731
    # A window total from 5-minute sums: average per 5 min x number of 5-minute periods (independent of the scrape interval).
    total = lambda m, rng, n: f'(sum(avg_over_time(aws_crms_onboarding_{m}_sum[{rng}])) * {n}) or vector(0)'  # noqa: E731
    b.section("GitHub Copilot and publishing from the workspace")
    b.stat("ship-watch runs (last hour)", total("ship_watch_runs", "1h", 12),
           "The CronJob runs every 2 minutes, so about 30 an hour when it is switched on (SHIP_WATCH_MODE log or live). 0 = suspended.",  # R: 0 = suspende
           w=6, thresholds=[{"color": "orange", "value": None}, {"color": "green", "value": 20}])
    b.stat("ship-watch failed runs (24 h)", total("ship_watch_run_failed", "24h", 288),
           "The whole run failed (for example the tracker store could not be read). The next run tries again.", w=6, thresholds=GOOD_LOW)  # R: thresholds=GOOD
    b.stat("Merged on GitHub \u2192 checks started (7 days)", total("ship_watch_merged", "7d", 2016),
           "Workspace pull requests merged on GitHub that started the App Store checks (or told the person the next step) without anyone opening the portal.", w=6)  # R: without an
    b.stat("Pull requests the watcher could not read (24 h)", total("ship_watch_tracker_errors", "24h", 288),
           "One pull request failed in a run and is tried again next run (for example the person disconnected GitHub).", w=6,
           thresholds=[{"color": "green", "value": None}, {"color": "orange", "value": 1}, {"color": "red", "value": 30}])
    b.series("Copilot licence checks by answer (per 5 min)", [
        (ob("copilot_check_licensed"), "licensed"),
        (ob("copilot_check_no_licence"), "no licence"),
        (ob("copilot_check_unknown"), "unknown (GitHub checks at sign-in)"),
        (ob("copilot_check_not_emu_account"), "not a corporate account")],
        "What the portal learned when someone picked GitHub Copilot. 'unknown' is normal until the Copilot seat permission (README) is granted.",  # R: (README
        w=24, stack=True)
    return b


# ---------------------------------------------------------------- Platform (sample-users, 08-operations-scale.md)
# Four boards for the hub's operators: front door, assistant (orchestrator + model gateway), hosted spaces, capacity.
# Only metrics that exist in this cluster (21 Dec 2026): kube-state-metrics, cAdvisor, the ALB/gateway CloudWatch
# exporter series, platform_orchestrator_* (PodMonitor sample-agents), the crms:* recording rules, and the ops collector's
# gauge platform_ops_capacity (tenant hub-ops; empty until it runs). The hub BFF has no /metrics yet: no latency panels.
HUB = "sample-users|sample-agents|hub-ops|sample-gateway|onboarding|sample-store|sample-curator|sample-catalog|hosting|sample-studio"  # R: sample-studio
FAILED_TURN = ('outcome!~"done|paused|rejected|aborted|run_not_paused|reason_required|confirmation_mismatch|bad_request|'
               'approval_expired"')  # = the PlatformOrchestratorFailedRuns rule (kube-prometheus-stack values.yaml)
HUB_ALERTS = 'ALERTS{alertstate="firing",alertname=~"Platform.+"}'
TO_OPS = "Platform **Ops** pages: [example.internal/ops](https://example.internal/ops) (runbooks, capacity, the Ops assistant)."


def tg_app(ns, expr):
    """An ALB target-group series turned into the tenant's (TG_APP), kept for one namespace."""
    return f'sum({TG_APP.format(expr=expr)} and on (exported_namespace) label_replace(vector(1), "exported_namespace", "{ns}", "", ""))'  # R: "{ns}", "",


def platform_frontdoor():
    ns = 'namespace="sample-users"'
    req = tg_app("sample-users", f"sum by (dimension_TargetGroup) (aws_applicationelb_request_count_sum{{{TG}}})")
    err = tg_app("sample-users", f"sum by (dimension_TargetGroup) (aws_applicationelb_httpcode_target_5_xx_count_sum{{{TG}}})")
    b = Board("crms-platform-frontdoor", "Platform \u2014 front door (example.internal)",
              "**The front door** = the hub's web app and BFF (tenant `sample-users`, one pod = BFF + sign-in proxy). "
              "Requests come from the load balancer (CloudWatch, 5-minute sums, a few minutes late). "
              "No response-time panel yet: the BFF exports no `/metrics` (08 \u00a78.2 front door p95). " + TO_OPS)
    b.stat("Status", 'crms:service_status{namespace="sample-users"}', "What users see (the status page's signal).",
           w=4, mappings=STATUS_MAP)
    b.stat("Copies ready", f'sum(kube_pod_status_ready{{{ns},condition="true"}}) or vector(0)', "Pods that pass their health check.",  # R: health check."
           w=4, thresholds=[{"color": "red", "value": None}, {"color": "orange", "value": 1}, {"color": "green", "value": 2}])
    b.stat("Copies now / most allowed", f'max(kube_horizontalpodautoscaler_status_current_replicas{{{ns}}}) / max(kube_horizontalpodautoscaler_spec_max_replicas{{{ns}}})',  # R: max(kube_horizontalpod
           "The autoscaler's current count as a share of its maximum. 100 % for 10 minutes = alert PlatformHpaAtMax.", unit="percentunit", w=4,  # R: unit="percent
           thresholds=[{"color": "green", "value": None}, {"color": "orange", "value": 0.75}, {"color": "red", "value": 1}])
    b.stat("Requests (last 5 min)", f"{req} or vector(0)", "Through the load balancer to example.internal.", w=4)
    b.stat("Server errors (share, last 5 min)", f"({err} / {req}) or vector(0)", "5xx answers from the app / all requests.",
           unit="percentunit", w=4, thresholds=[{"color": "green", "value": None}, {"color": "orange", "value": 0.02}, {"color": "red", "value": 0.05}])  # R: {"color": "re
    b.stat("Platform alerts firing", f"count({HUB_ALERTS}) or vector(0)", "All Platform* alerts (any tenant). The list is on the home page.",  # R: on the hom
           w=4, thresholds=WARN_LOW)
    b.series("Requests and server errors (per 5 min)", [(req, "requests"), (err, "server errors (5xx)")], "", w=12)
    b.series("Copies", [
        (f'max(kube_deployment_spec_replicas{{{ns}}})', "wanted"),
        (f'max(kube_deployment_status_replicas_available{{{ns}}})', "available"),
        (f'max(kube_horizontalpodautoscaler_spec_max_replicas{{{ns}}})', "most allowed (HPA max)")], "", w=12)
    b.series("CPU (cores)", [
        (f'sum by (container) (rate(container_cpu_usage_seconds_total{{{ns},container!="",image!=""}}[5m]))', "used {{container}}"),
        (f'sum(kube_pod_container_resource_requests{{{ns},resource="cpu"}})', "reserved (requests)")], "The HPA scales on CPU.")
    b.series("Memory", [(f'sum by (container) (container_memory_working_set_bytes{{{ns},container!="",image!=""}})', "{{container}}")], "", unit="bytes")  # R: "{{container}}"
    b.series("Restarts (per hour)", [(f'sum by (pod) (increase(kube_pod_container_status_restarts_total{{{ns}}}[1h])) > 0', "{{pod}}")], "")  # R: "{{pod}}
    b.series("Load balancer copies", [
        (tg_app("sample-users", f"min by (dimension_TargetGroup) (aws_applicationelb_healthy_host_count_minimum{{{TG}}})"), "healthy"),  # R: "healthy
        (tg_app("sample-users", f"max by (dimension_TargetGroup) (aws_applicationelb_un_healthy_host_count_maximum{{{TG}}})"), "unhealthy")],  # R: "unhe
        "Registered behind example.internal.")
    b.section("The services the front door calls (each degrades its own module)")
    b.table("Hub services", [
        (f'max by (namespace, deployment) (kube_deployment_spec_replicas{{namespace=~"{HUB}"}})', ""),
        (f'max by (namespace, deployment) (kube_deployment_status_replicas_available{{namespace=~"{HUB}"}})', ""),
        (f'max by (namespace) (crms:service_status{{namespace=~"{HUB}"}})', "")],
        "Wanted vs available copies per hub Deployment; Status where the status page tracks the tenant. "
        "0 available for 5 minutes = alert PlatformModuleHealthFailing.",
        {"namespace": "Tenant", "deployment": "Deployment", "Value #A": "Wanted", "Value #B": "Available", "Value #C": "Status"},
        h=10, overrides=[col("Status", mappings=STATUS_MAP, color=True), col("Wanted", decimals=0), col("Available", decimals=0)])
    return b


def platform_assistant():
    ns = 'namespace="sample-agents"'
    turns = "platform_orchestrator_turns_total"
    b = Board("crms-platform-assistant", "Platform \u2014 assistant (orchestrator and model gateway)",
              "**The assistant** = the Hub Orchestrator (tenant `sample-agents`, `/metrics` via PodMonitor) and the model gateway it "  # R: gateway it
              "calls (tenant `sample-gateway`; counts from its log lines via CloudWatch, 5-minute sums). A *turn* is one "
              "question or one approval; *failed* excludes what the person caused (stopped, rejected, expired). " + TO_OPS)
    b.stat("Runs in flight", "sum(platform_orchestrator_runs_in_flight) or vector(0)",
           "Turns streaming now (the autoscaler's metric: average 10 per copy).", w=4)
    b.stat("Turns (last hour)", f"sum(increase({turns}[1h])) or vector(0)", "Questions and approvals answered.", w=4, decimals=0)
    b.stat("Failed turns (share, 15 min)",
           f"(sum(rate({turns}{{{FAILED_TURN}}}[15m])) or vector(0)) / sum(rate({turns}[15m]))",
           "Above 10 % for 10 minutes (with >= 20 turns) = alert PlatformOrchestratorFailedRuns.", unit="percentunit", w=4,
           thresholds=[{"color": "green", "value": None}, {"color": "orange", "value": 0.05}, {"color": "red", "value": 0.1}])
    b.stat("Copies now / most allowed", f'max(kube_horizontalpodautoscaler_status_current_replicas{{{ns}}}) / max(kube_horizontalpodautoscaler_spec_max_replicas{{{ns}}})',  # R: max(kube_horizontalpod
           "Autoscaler 2\u20138 on runs in flight.", unit="percentunit", w=4,
           thresholds=[{"color": "green", "value": None}, {"color": "orange", "value": 0.75}, {"color": "red", "value": 1}])
    b.stat("AI calls (last 5 min)", "sum(aws_crms_modelgateway_upstream_requests_sum) or vector(0)",
           "Every model call through the gateway (the hub's and the portals').", w=4)
    b.stat("Foundry key rejected (10 min)", "max(max_over_time(aws_crms_modelgateway_foundry_auth_rejected_sum[10m])) or vector(0)",
           "401/403 from Azure AI Foundry: AI help is down (alert CrmsFoundryKeyRejected).", w=4, thresholds=GOOD_LOW)
    b.series("Turns per minute by outcome", [(f"sum by (outcome) (rate({turns}[5m])) * 60", "{{outcome}}")],
             "done / paused (waiting for approval) / rejected / aborted, or the error code.", stack=True)
    b.series("Runs in flight and copies", [
        ("sum(platform_orchestrator_runs_in_flight)", "runs in flight"),
        (f"max(kube_horizontalpodautoscaler_status_current_replicas{{{ns}}})", "copies"),
        (f"max(kube_horizontalpodautoscaler_status_desired_replicas{{{ns}}})", "copies wanted by the autoscaler")], "")
    b.series("Approvals (per hour)", [("sum by (decision, result) (increase(platform_orchestrator_approvals_total[1h]))", "{{decision}} {{result}}")],  # R: "{{decisio
             "Approve / reject on the approval cards, by result.")
    b.series("Refused and MCP (per hour)", [
        ("sum(increase(platform_orchestrator_auth_refused_total[1h]))", "refused (401)"),
        ("sum by (result) (increase(platform_orchestrator_mcp_requests_total[1h]))", "MCP {{result}}")],
        "401 = no or a bad hub ID token. MCP = pi / Copilot through the BFF.")
    b.series("AI calls and errors (per 5 min)", [
        ("sum(aws_crms_modelgateway_upstream_requests_sum)", "calls"),
        ("sum(aws_crms_modelgateway_upstream_server_errors_sum)", "server errors"),
        ("sum(aws_crms_modelgateway_foundry_auth_rejected_sum)", "key rejected")],
        "No 429 (quota) count yet: the gateway's log metrics have no 429 filter. Details: CRMS \u2014 model gateway.")
    b.series("Event subscriber", [("sum(platform_orchestrator_subscriber_listening)", "copies holding the lock"),
                                  ("sum by (result) (rate(platform_orchestrator_events_total[5m])) * 60", "events/min {{result}}")],
             "Exactly one copy should hold the lock (it turns hub events into suggestions).")
    b.series("CPU (cores)", [(f'sum by (pod) (rate(container_cpu_usage_seconds_total{{{ns},container!="",image!=""}}[5m]))', "{{pod}}")], "")  # R: "{{pod}
    b.series("Memory", [(f'sum by (pod) (container_memory_working_set_bytes{{{ns},container!="",image!=""}})', "{{pod}}")], "", unit="bytes")  # R: "", unit
    return b


def platform_hosting():
    spaces = f'namespace!~"{HUB}"'
    b = Board("crms-platform-hosting", "Platform \u2014 hosted spaces",
              "**Hosted spaces** = the container apps people run on the platform (Deployment `web` per tenant; the "
              "`crms:container_app:*` rules, the numbers the eks-store checker reads). The hosting controller "
              "(tenant `hosting`) shows up here once it runs. 30 minutes unhealthy = alert PlatformHostedSpaceUnhealthy (ops); "
              "the owner is told by Platform. " + TO_OPS)
    b.stat("Spaces", f'count(crms:container_app:replicas_desired{{{spaces}}} > 0) or vector(0)', "Container apps that should run.", w=6)  # R: should run.",
    b.stat("Spaces with fewer copies than planned",
           f'count(crms:container_app:replicas_available{{{spaces}}} < on (namespace) crms:container_app:replicas_desired) or vector(0)',  # R: or vector
           "Now (the alert waits 30 minutes).", w=6, thresholds=WARN_LOW)
    b.stat("Spaces with no healthy copy behind their address",
           f'count(crms:container_app:lb_healthy_min{{{spaces}}} == 0) or vector(0)', "Load balancer (CloudWatch).", w=6, thresholds=WARN_LOW)  # R: w=6, thresholds
    b.stat("Hosting controller copies ready", 'sum(kube_pod_status_ready{namespace="hosting",condition="true"}) or vector(0)',
           "0 until tenant hosting runs the controller.", w=6)
    b.table("Spaces now", [
        (f'crms:container_app:replicas_desired{{{spaces}}}', ""),
        (f'crms:container_app:replicas_available{{{spaces}}}', ""),
        (f'crms:container_app:replicas_updated{{{spaces}}}', ""),
        (f'crms:container_app:restarts_15m{{{spaces}}}', ""),
        (f'crms:container_app:lb_healthy_min{{{spaces}}}', ""),
        (f'count by (namespace) (crms:container_app:running_image{{{spaces}}})', "")],
        "One row per space. Images = distinct image digests running (2 during a rollout, else 1).",
        {"namespace": "Space", "Value #A": "Wanted", "Value #B": "Available", "Value #C": "Updated", "Value #D": "Restarts (15 min)",
         "Value #E": "Healthy behind address", "Value #F": "Images"},
        hide=("__name__",), h=10,
        overrides=[col(n, decimals=0) for n in ("Wanted", "Available", "Updated", "Restarts (15 min)", "Healthy behind address", "Images")])  # R: address", "Im
    b.series("Available vs wanted copies", [
        (f'crms:container_app:replicas_available{{{spaces}}}', "{{namespace}} available"),
        (f'crms:container_app:replicas_desired{{{spaces}}}', "{{namespace}} wanted")], "")
    b.series("Restarts (last 15 min)", [(f'crms:container_app:restarts_15m{{{spaces}}} > 0', "{{namespace}}")], "")
    return b


def platform_capacity():
    ratio = lambda r: (f'sum(min without (resource) (kube_resourcequota{{type="hard", resource=~"{r}|requests.{r}"}}))'  # noqa: E731
                       f' / sum(kube_node_status_allocatable{{resource="{r}"}})')
    cap = 'platform_ops_capacity'
    b = Board("crms-platform-capacity", "Platform \u2014 capacity",
              "**Where the limits are** (08 \u00a78.2): tenant quotas vs what the machines give, Karpenter pools, autoscalers at "
              "their maximum, and the rows the ops collector measures (GitHub App installations, certificates, load balancer "
              "certificate slots, hub DB connections; empty until the collector runs in tenant `hub-ops`). Budget in Git: "
              "`scripts/quota-budget.py`. " + TO_OPS, time_from="now-24h", refresh="5m")
    over = [{"color": "green", "value": None}, {"color": "orange", "value": 1.2}, {"color": "red", "value": 1.5}]
    b.stat("CPU quotas / machines", ratio("cpu"), "Sum of tenant CPU quotas / allocatable CPU of the nodes now. 1.5 for 5 minutes = alert.",  # R: 5 minutes =
           unit="percentunit", w=4, thresholds=over)
    b.stat("Memory quotas / machines", ratio("memory"), "The same for memory.", unit="percentunit", w=4, thresholds=over)
    b.stat("Pods waiting (Pending)", 'sum(kube_pod_status_phase{phase="Pending"} == 1) or vector(0)',
           "Waiting for a machine or blocked by quota. > 2 minutes is a capacity signal.", w=4, thresholds=WARN_LOW)
    # RECONSTRUCTED: original lines 540-572 were not photographed. The panels from here to the section "Measured by the ops
    # collector" are written from the intro text above (tenant quotas, Karpenter pools, autoscalers at their maximum).
    b.stat("Autoscalers at their maximum",
           'count(kube_horizontalpodautoscaler_status_current_replicas >= on (namespace, horizontalpodautoscaler) '
           'kube_horizontalpodautoscaler_spec_max_replicas) or vector(0)',
           "Apps that cannot add more copies. 10 minutes = alert PlatformHpaAtMax.", w=4, thresholds=WARN_LOW)
    b.stat("Machines", 'count(kube_node_info)', "Cluster machines (nodes) running now.", w=4)
    b.stat("GitHub App installations", f'max({cap}{{cluster="github"}})', "Measured by the ops collector.", w=4)
    b.section("Tenant quotas and machines")
    b.series("CPU: quotas vs machines vs reserved", [
        ('sum(min without (resource) (kube_resourcequota{type="hard", resource=~"cpu|requests.cpu"}))', "tenant quotas"),
        ('sum(kube_node_status_allocatable{resource="cpu"})', "machines"),
        ('sum(kube_pod_container_resource_requests{resource="cpu"})', "reserved (requests)")], "Cores.")
    b.series("Memory: quotas vs machines vs reserved", [
        ('sum(min without (resource) (kube_resourcequota{type="hard", resource=~"memory|requests.memory"}))', "tenant quotas"),
        ('sum(kube_node_status_allocatable{resource="memory"})', "machines"),
        ('sum(kube_pod_container_resource_requests{resource="memory"})', "reserved (requests)")], "", unit="bytes")
    b.series("Karpenter pools: CPU used of limit", [
        ('max by (nodepool) (karpenter_nodepools_usage{resource_type="cpu"}) / max by (nodepool) (karpenter_nodepools_limit{resource_type="cpu"})',
         "{{nodepool}}")], "At 100 % the pool starts no more machines.", unit="percentunit")
    b.series("Autoscalers: copies now / most allowed", [
        ('max by (namespace) (kube_horizontalpodautoscaler_status_current_replicas / on (namespace, horizontalpodautoscaler) '
         'kube_horizontalpodautoscaler_spec_max_replicas)', "{{namespace}}")], "", unit="percentunit")
    # RECONSTRUCTED: end of the part that was not photographed
    b.section("Measured by the ops collector (08 \u00a78.2 rows; Ops \u203a capacity shows the same with thresholds)")
    b.table("Newest rows", [(f'max by (cluster, metric) ({cap})', "")],
            "cluster = the cluster, or global / hub / github. Empty until the collector (tenant hub-ops) runs.",
            {"cluster": "Cluster", "metric": "Row", "Value": "Value"}, w=12, h=10)
    b.series("Certificates: days left", [
        (f'min({cap}{{cluster="global", metric="cert_expiry_days"}})', "Platform hosts (collector TLS check)"),
        ('min(aws_certificatemanager_days_to_expiry_minimum)', "ACM (CloudWatch)")],
        "Alerts at < 30 days.", w=12, h=10)
    b.series("Load balancer certificate slots", [(f'max by (cluster) ({cap}{{metric="alb_certs"}})', "{{cluster}} certificates (of 25)"),  # R: certificates (of 2
                                                 (f'max by (cluster) ({cap}{{metric="alb_rules"}})', "{{cluster}} rules (of 100)")],
             "Per listener (08 \u00a78.2). Empty until the collector has read-only ALB access.")
    b.series("Hub DB connections (% of max)", [(f'max({cap}{{cluster="hub", metric="db_connections_pct"}})', "connections")],
             "Lakebase. 08 \u00a78.2: > 80 % = pool sizing or a bigger class.", unit="percent")
    return b


BOARDS = {"overview": overview, "tenants": tenants, "alb": alb, "aurora": aurora,
          "sample-gateway": model_gateway, "workspaces": workspaces,
          "platform-frontdoor": platform_frontdoor, "platform-assistant": platform_assistant, "platform-hosting": platform_hosting,
          "platform-capacity": platform_capacity}


def render(name, board):
    body = json.dumps(board.json(), indent=2, ensure_ascii=True)
    indented = "\n".join(("    " + line) if line else "" for line in body.splitlines())
    return (f"# GENERATED by scripts/gen-dashboards.py - edit the script, then run it. Do not edit by hand.\n"
            f"# Grafana dashboard '{board.title}' (WP-04), picked up by the Grafana sidecar (label grafana_dashboard).\n"
            "apiVersion: v1\nkind: ConfigMap\nmetadata:\n"
            f"  name: crms-dashboard-{name}\n  namespace: monitoring\n  labels:\n    grafana_dashboard: \"1\"\n"
            f"data:\n  crms-{name}.json: |\n{indented}\n")


def main():
    check = "--check" in sys.argv
    stale = []
    for name, fn in BOARDS.items():
        path = OUT / f"dashboard-{name}.yaml"
        text = render(name, fn())
        if check:
            if not path.exists() or path.read_text() != text:
                stale.append(str(path))
        else:
            path.write_text(text)
    if stale:
        sys.exit("out of date (run python3 scripts/gen-dashboards.py): " + ", ".join(stale))


if __name__ == "__main__":
    main()
