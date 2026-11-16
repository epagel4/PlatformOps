{{- define "lib.hpa" -}}
{{- $s := .svc -}}
{{- if and $s.autoscaling.enabled (not $s.keda.enabled) }}
---
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
  name: {{ .name }}
  labels: {{- include "lib.labels" . | nindent 4 }}
spec:
  {{- if $s.rollout.enabled }}
  scaleTargetRef: { apiVersion: argoproj.io/v1alpha1, kind: Rollout, name: {{ .name }} }
  {{- else }}
  scaleTargetRef: { apiVersion: apps/v1, kind: Deployment, name: {{ .name }} }
  {{- end }}
  minReplicas: {{ $s.autoscaling.minReplicas }}
  maxReplicas: {{ $s.autoscaling.maxReplicas }}
  metrics:
    - type: Resource
      resource: { name: cpu, target: { type: Utilization, averageUtilization: {{ $s.autoscaling.targetCPUUtilization }} } }
  behavior:
    # O pico de CPU do JIT no startup dura menos de 1 min: sem esta janela, todo deploy dispara scale-out (medido na Fase 3).
    scaleUp: { stabilizationWindowSeconds: 60 }
    scaleDown: { stabilizationWindowSeconds: 300 }
{{- end }}
{{- end -}}

{{/* KEDA cria e gerencia o próprio HPA: com keda.enabled, o HPA de CPU acima não é renderizado e a CPU vira um trigger extra. */}}
{{- define "lib.scaledObject" -}}
{{- $s := .svc -}}
{{- if $s.keda.enabled }}
{{- $k := $s.keda.kafka }}
---
apiVersion: keda.sh/v1alpha1
kind: ScaledObject
metadata:
  name: {{ .name }}
  labels: {{- include "lib.labels" . | nindent 4 }}
spec:
  scaleTargetRef: { name: {{ .name }} }
  minReplicaCount: {{ $s.keda.minReplicas }}
  maxReplicaCount: {{ $s.keda.maxReplicas }}
  triggers:
    - type: kafka
      metadata:
        bootstrapServers: {{ required (printf "services.%s.keda.kafka.bootstrapServers" .name) $k.bootstrapServers | quote }}
        consumerGroup: {{ required (printf "services.%s.keda.kafka.consumerGroup" .name) $k.consumerGroup | quote }}
        topic: {{ required (printf "services.%s.keda.kafka.topic" .name) $k.topic | quote }}
        lagThreshold: {{ $k.lagThreshold | quote }}
    {{- if $s.keda.cpuTrigger }}
    - type: cpu
      metricType: Utilization
      metadata: { value: {{ $s.autoscaling.targetCPUUtilization | quote }} }
    {{- end }}
{{- end }}
{{- end -}}

{{/* maxUnavailable: 1 nunca trava um drain, mesmo com 1 réplica (minAvailable: 1 travaria). */}}
{{- define "lib.pdb" -}}
{{- if .svc.pdb.enabled }}
---
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: {{ .name }}
  labels: {{- include "lib.labels" . | nindent 4 }}
spec:
  maxUnavailable: 1
  selector:
    matchLabels: {{- include "lib.selectorLabels" . | nindent 6 }}
{{- end }}
{{- end -}}
