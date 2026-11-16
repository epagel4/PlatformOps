{{/*
Default deny: entrada só do próprio namespace, do Gateway (se houver rota) e do Prometheus (porta de management).
Saída só para DNS, o próprio namespace, o coletor OTel e os destinos declarados em global.egressTo + services.X.networkPolicy.egressTo.
*/}}
{{- define "lib.networkPolicy" -}}
{{- $s := .svc -}}
{{- $g := .root.Values.global -}}
{{- if $s.networkPolicy.enabled }}
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: {{ .name }}
  labels: {{- include "lib.labels" . | nindent 4 }}
spec:
  podSelector:
    matchLabels: {{- include "lib.selectorLabels" . | nindent 6 }}
  policyTypes: [Ingress, Egress]
  ingress:
    - from: [{ podSelector: {} }]
      ports: [{ port: http }]
    {{- if $s.route.host }}
    - from: [{ namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: {{ $g.gateway.namespace }} } } }]
      ports: [{ port: http }]
    {{- end }}
    - from: [{ namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: {{ $g.observabilityNamespace }} } } }]
      ports: [{ port: management }]
    {{- range $s.networkPolicy.ingressFrom }}
    - from: [{ namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: {{ .namespace }} } } }]
      ports: [{ port: {{ .port | default "http" }} }]
    {{- end }}
  egress:
    - to: [{ namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: kube-system } }, podSelector: { matchLabels: { k8s-app: kube-dns } } }]
      ports: [{ port: 53, protocol: UDP }, { port: 53, protocol: TCP }]
    - to: [{ podSelector: {} }]
    - to: [{ namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: {{ $g.observabilityNamespace }} } } }]
      ports: [{ port: 4317 }, { port: 4318 }]
    {{- range concat (default list $g.egressTo) $s.networkPolicy.egressTo }}
    {{- if .cidr }}
    # Serviço gerenciado fora do cluster (RDS, ElastiCache, MSK): liberado por CIDR das subnets de dados.
    - to: [{ ipBlock: { cidr: {{ .cidr }} } }]
    {{- else }}
    - to: [{ namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: {{ .namespace }} } } }]
    {{- end }}
      ports: [{{- range $i, $p := .ports }}{{ if $i }}, {{ end }}{ port: {{ $p }} }{{- end }}]
    {{- end }}
{{- end }}
{{- end -}}

{{- define "lib.httpRoute" -}}
{{- $g := .root.Values.global -}}
{{- with .svc.route.host }}
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: {{ $.name }}
  labels: {{- include "lib.labels" $ | nindent 4 }}
spec:
  parentRefs: [{ name: {{ $g.gateway.name }}, namespace: {{ $g.gateway.namespace }}, sectionName: https }]
  hostnames: [{{ printf "%s.%s" . $g.domain | quote }}]
  rules:
    {{- if $.svc.rollout.enabled }}
    # Pesos geridos pelo Argo Rollouts durante o canary (o Argo CD ignora a diferença: ver ApplicationSet).
    - backendRefs:
        - { name: {{ $.name }}, port: 80, weight: 100 }
        - { name: {{ $.name }}-canary, port: 80, weight: 0 }
    {{- else }}
    - backendRefs: [{ name: {{ $.name }}, port: 80 }]
    {{- end }}
{{- end }}
{{- end -}}

{{/*
PodMonitor (não ServiceMonitor): com canary, o Argo Rollouts restringe o Service stable aos pods da revisão stable,
e um ServiceMonitor nunca raspava os pods do canary (a análise ficou Inconclusive na Fase 7). Raspando por pod,
stable e canary entram; job e service são reescritos com o nome do serviço, então dashboards e SLOs não mudam.
*/}}
{{- define "lib.serviceMonitor" -}}
{{- if .root.Values.global.serviceMonitor }}
---
apiVersion: monitoring.coreos.com/v1
kind: PodMonitor
metadata:
  name: {{ .name }}
  labels: {{- include "lib.labels" . | nindent 4 }}
spec:
  selector:
    matchLabels: {{- include "lib.selectorLabels" . | nindent 6 }}
  # Hash da revisão (Argo Rollouts) vira label das séries: a análise do canary mede só os pods novos.
  podTargetLabels: [rollouts-pod-template-hash]
  podMetricsEndpoints:
    - port: management
      path: /actuator/prometheus
      interval: 30s
      relabelings:
        - { targetLabel: job, replacement: {{ .name }} }
        - { targetLabel: service, replacement: {{ .name }} }
{{- end }}
{{- end -}}
