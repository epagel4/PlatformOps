{{- define "lib.selectorLabels" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/part-of: {{ .root.Values.global.project }}
{{- end -}}

{{- define "lib.labels" -}}
{{ include "lib.selectorLabels" . }}
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
helm.sh/chart: {{ .root.Chart.Name }}-{{ .root.Chart.Version }}
{{- with .svc.image.tag }}
app.kubernetes.io/version: {{ . | quote }}
{{- end }}
{{- end -}}

{{- define "lib.image" -}}
{{- $i := .svc.image -}}
{{- $repo := required (printf "services.%s.image.repository é obrigatório" .name) $i.repository -}}
{{- $reg := .root.Values.global.imageRegistry -}}
{{- $full := $repo -}}
{{- if $reg }}{{ $full = printf "%s/%s" $reg $repo }}{{ end -}}
{{- if $i.digest -}}
{{ $full }}@{{ $i.digest }}
{{- else if $i.tag -}}
{{ $full }}:{{ $i.tag }}
{{- else -}}
{{ fail (printf "services.%s.image: informe digest ou tag" .name) }}
{{- end -}}
{{- end -}}

{{/* Ponto de entrada: um bloco de objetos por serviço declarado em .Values.services. */}}
{{- define "lib.all" -}}
{{- range $name, $raw := .Values.services }}
{{- $ctx := dict "root" $ "name" $name "svc" (fromYaml (include "lib.merge" (dict "svc" $raw))) }}
{{ include "lib.serviceAccount" $ctx }}
{{ include "lib.service" $ctx }}
{{ include "lib.deployment" $ctx }}
{{ include "lib.hpa" $ctx }}
{{ include "lib.scaledObject" $ctx }}
{{ include "lib.pdb" $ctx }}
{{ include "lib.networkPolicy" $ctx }}
{{ include "lib.httpRoute" $ctx }}
{{ include "lib.serviceMonitor" $ctx }}
{{- end }}
{{- end -}}
