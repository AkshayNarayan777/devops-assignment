{{/* Resource name: the release name (= tenant name, e.g. "user1"). */}}
{{- define "tenant-site.fullname" -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "tenant-site.tenant" -}}
{{- required "tenant is required (e.g. --set tenant=user1)" .Values.tenant -}}
{{- end -}}

{{- define "tenant-site.imageTag" -}}
{{- .Values.image.tag | default .Chart.AppVersion -}}
{{- end -}}

{{- define "tenant-site.appVersion" -}}
{{- .Values.app.version | default (include "tenant-site.imageTag" .) -}}
{{- end -}}

{{- define "tenant-site.selectorLabels" -}}
app.kubernetes.io/name: tenant-site
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "tenant-site.labels" -}}
{{ include "tenant-site.selectorLabels" . }}
app.kubernetes.io/version: {{ include "tenant-site.appVersion" . | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
platform.yotta/tenant: {{ include "tenant-site.tenant" . }}
{{- end -}}

{{/* Traefik middleware reference: <namespace>-<name>@kubernetescrd */}}
{{- define "tenant-site.redirectMiddleware" -}}
{{- printf "%s-redirect-https@kubernetescrd" .Release.Namespace -}}
{{- end -}}

{{- define "tenant-site.hasTraefikCRD" -}}
{{- if .Capabilities.APIVersions.Has "traefik.io/v1alpha1/Middleware" -}}true{{- end -}}
{{- end -}}
