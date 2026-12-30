{{- define "tenant.name" -}}
{{- $t := required "tenant is required in tenant.yaml" .Values.tenant -}}
{{- if not (regexMatch "^[a-z][a-z0-9-]{1,28}[a-z0-9]$" $t) -}}
{{- fail (printf "tenant %q must be a DNS label (3-30 chars)" $t) -}}
{{- end -}}
{{- if eq $t "oauth2" -}}
{{- fail "tenant name oauth2 is reserved (corporate sign-in uses /oauth2 on the shared host)" -}}
{{- end -}}
{{- if not (has .Values.os (list "linux" "windows")) -}}
{{- fail "os must be linux or windows" -}}
{{- end -}}
{{- $t -}}
{{- end -}}

{{/* DNS label of the tenant's host-based hostname (<hostLabel>.<parentDomain>); default = tenant name. */}}
{{- define "tenant.hostLabel" -}}
{{- $h := default (include "tenant.name" .) .Values.hostLabel -}}
{{- if not (regexMatch "^[a-z][a-z0-9-]{1,61}[a-z0-9]$" $h) -}}
{{- fail (printf "hostLabel %q must be a DNS label" $h) -}}
{{- end -}}
{{- /* Hostnames of the platform UIs on the shared gateway (platform-gateway values.platformRoutes). */ -}}
{{- if has $h (list "argocd" "grafana" "prometheus" "alertmanager" "www") -}}
{{- fail (printf "hostLabel %q is reserved for the platform" $h) -}}
{{- end -}}
{{- $h -}}
{{- end -}}

{{/* DNS zone the tenant publishes on: apps (parentDomain) | platform (platformDomain). */}}
{{- define "tenant.domain" -}}
{{- $d := default "apps" .Values.domain -}}
{{- if not (has $d (list "apps" "platform")) -}}
{{- fail (printf "domain %q must be apps or platform" $d) -}}
{{- end -}}
{{- $d -}}
{{- end -}}

{{/*
RECONSTRUCTED: original line 37 to the end was not photographed. The helpers below are the ones the photographed
templates call (tenant.labels, .source, .signIn, .roleArn, .hosting, .ssoMode, .ssoSidecar, .customHost, .spaceHost).
*/}}
{{- define "tenant.labels" -}}
crms.io/tenant: {{ include "tenant.name" . }}
app.kubernetes.io/managed-by: argocd
app.kubernetes.io/part-of: crms-tenants
{{- end -}}

{{/* Where the tenant came from: "" | container-request ("Run a container" portal). */}}
{{- define "tenant.source" -}}
{{- $s := default "" .Values.source -}}
{{- if not (has $s (list "" "container-request")) -}}
{{- fail (printf "source %q must be empty or container-request" $s) -}}
{{- end -}}
{{- $s -}}
{{- end -}}

{{/* shell = only reachable through the platform's corporate sign-in; none = the app's own routes. */}}
{{- define "tenant.signIn" -}}
{{- $s := default "none" .Values.access.signIn -}}
{{- if not (has $s (list "none" "shell")) -}}
{{- fail (printf "access.signIn %q must be none or shell" $s) -}}
{{- end -}}
{{- if and (eq $s "shell") (not .Values.signInLayer.enabled) -}}
{{- fail "access.signIn: shell needs signInLayer.enabled" -}}
{{- end -}}
{{- $s -}}
{{- end -}}

{{/* IAM role created by terraform/tenants. */}}
{{- define "tenant.roleArn" -}}
{{- printf "%s%s" (required "cluster.tenantRoleArnPrefix is required" .Values.cluster.tenantRoleArnPrefix) (include "tenant.name" .) -}}
{{- end -}}

{{/* S8 hosting space: "true" or empty. */}}
{{- define "tenant.hosting" -}}
{{- if .Values.hosting -}}
{{- if ne .Values.os "linux" -}}{{- fail "hosting: true is Linux only" -}}{{- end -}}
true
{{- end -}}
{{- end -}}

{{/* shared | app | none (hosting spaces only). */}}
{{- define "tenant.ssoMode" -}}
{{- $m := default "" .Values.sso.mode -}}
{{- if include "tenant.hosting" . -}}
{{- $m = default "shared" $m -}}
{{- if not (has $m (list "shared" "app" "none")) -}}
{{- fail (printf "sso.mode %q must be shared, app or none" $m) -}}
{{- end -}}
{{- $m -}}
{{- else if or $m .Values.sso.allowedGroups -}}
{{- fail "sso needs hosting: true" -}}
{{- end -}}
{{- end -}}

{{/* "true" when the space's pods carry the sign-in sidecar. */}}
{{- define "tenant.ssoSidecar" -}}
{{- if and (include "tenant.hosting" .) (ne (include "tenant.ssoMode" .) "none") -}}true{{- end -}}
{{- end -}}

{{- define "tenant.customHost" -}}
{{- with .Values.customHost -}}
{{- if not (include "tenant.hosting" $) -}}{{- fail "customHost needs hosting: true" -}}{{- end -}}
{{- if not (regexMatch "^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$" .) -}}
{{- fail (printf "customHost %q must be a lower-case FQDN" .) -}}
{{- end -}}
{{- if gt (len .) 63 -}}{{- fail "customHost must fit in a namespace label (63 characters)" -}}{{- end -}}
{{- . -}}
{{- end -}}
{{- end -}}

{{/* The hostname people use for a hosting space: customHost, else <hostLabel>.<parentDomain>. */}}
{{- define "tenant.spaceHost" -}}
{{- default (printf "%s.%s" (include "tenant.hostLabel" .) (required "cluster.parentDomain is required" .Values.cluster.parentDomain)) (include "tenant.customHost" .) -}}
{{- end -}}
