{{- define "np.subnetTerms" -}}
{{- range $id := splitList "," .Values.nodeSubnetIds }}
- id: {{ trim $id }}
{{- end }}
{{- end -}}

{{- define "np.metadataOptions" -}}
httpEndpoint: enabled
httpProtocolIPv6: disabled
httpTokens: required
# Linux pods use EKS Pod Identity -> pods never need IMDS
httpPutResponseHopLimit: 1
{{- end -}}

{{- define "np.disruption" -}}
consolidationPolicy: {{ .pool.consolidationPolicy }}
consolidateAfter: {{ .pool.consolidateAfter }}
budgets:
  - nodes: {{ .root.Values.disruption.maxParallel | quote }}
{{- if .root.Values.disruption.businessHoursFreeze.enabled }}
  - nodes: "0"
    reasons: ["Drifted", "Underutilized"]
    schedule: {{ .root.Values.disruption.businessHoursFreeze.schedule | quote }}
    duration: {{ .root.Values.disruption.businessHoursFreeze.duration }}
{{- end }}
{{- end -}}

{{- define "np.labels" -}}
app.kubernetes.io/managed-by: argocd
app.kubernetes.io/part-of: crms-platform
{{- end -}}
