{{- define "lib.serviceAccount" -}}
---
apiVersion: v1
kind: ServiceAccount
metadata:
  name: {{ .name }}
  labels: {{- include "lib.labels" . | nindent 4 }}
automountServiceAccountToken: false
{{- end -}}

{{- define "lib.service" -}}
---
apiVersion: v1
kind: Service
metadata:
  name: {{ .name }}
  labels: {{- include "lib.labels" . | nindent 4 }}
spec:
  selector: {{- include "lib.selectorLabels" . | nindent 4 }}
  ports:
    - { name: http, port: 80, targetPort: http }
    - { name: management, port: {{ .svc.managementPort }}, targetPort: management }
{{- if .svc.rollout.enabled }}
---
# O Rollouts aponta este Service só para os pods da revisão nova; o HTTPRoute divide o tráfego entre os dois.
apiVersion: v1
kind: Service
metadata:
  name: {{ .name }}-canary
  labels: {{- include "lib.labels" . | nindent 4 }}
    platformops.io/canary: "true"
spec:
  selector: {{- include "lib.selectorLabels" . | nindent 4 }}
  ports:
    - { name: http, port: 80, targetPort: http }
    - { name: management, port: {{ .svc.managementPort }}, targetPort: management }
{{- end }}
{{- end -}}

{{- define "lib.probe" -}}
httpGet: { path: {{ .path }}, port: management }
periodSeconds: {{ .cfg.periodSeconds }}
failureThreshold: {{ .cfg.failureThreshold }}
# 5 s: com o nó saturado (startup simultâneo de várias JVMs) 2 s gerava restarts em cascata (medido na Fase 6).
timeoutSeconds: 5
{{- end -}}

{{- define "lib.deployment" -}}
{{- $s := .svc -}}
{{- $g := .root.Values.global -}}
---
{{- if $s.rollout.enabled }}
apiVersion: argoproj.io/v1alpha1
kind: Rollout
{{- else }}
apiVersion: apps/v1
kind: Deployment
{{- end }}
metadata:
  name: {{ .name }}
  labels: {{- include "lib.labels" . | nindent 4 }}
spec:
  {{- if not (or $s.autoscaling.enabled $s.keda.enabled) }}
  replicas: {{ $s.replicas }}
  {{- end }}
  revisionHistoryLimit: 3
  {{- if $s.rollout.enabled }}
  # Canary por peso no HTTPRoute (plugin Gateway API) com análise em background a partir do 1º passo:
  # erro ou p99 fora do limite = abort e volta 100% para a stable, sem humano.
  strategy:
    canary:
      stableService: {{ .name }}
      canaryService: {{ .name }}-canary
      trafficRouting:
        plugins:
          argoproj-labs/gatewayAPI:
            httpRoute: {{ .name }}
            namespace: {{ .root.Release.Namespace }}
      analysis:
        templates: [{ templateName: {{ $s.rollout.analysisTemplate }}, clusterScope: true }]
        startingStep: 1
        args:
          - { name: namespace, value: {{ .root.Release.Namespace }} }
          - { name: service, value: {{ .name }} }
          - { name: canary-hash, valueFrom: { podTemplateHashValue: Latest } }
      steps: {{- toYaml $s.rollout.steps | nindent 8 }}
  {{- end }}
  selector:
    matchLabels: {{- include "lib.selectorLabels" . | nindent 6 }}
  template:
    metadata:
      labels: {{- include "lib.labels" . | nindent 8 }}
    spec:
      serviceAccountName: {{ .name }}
      automountServiceAccountToken: false
      terminationGracePeriodSeconds: {{ $s.terminationGracePeriodSeconds }}
      securityContext:
        runAsNonRoot: true
        runAsUser: 65532
        runAsGroup: 65532
        fsGroup: 65532
        seccompProfile: { type: RuntimeDefault }
      topologySpreadConstraints:
        - maxSkew: 1
          topologyKey: kubernetes.io/hostname
          whenUnsatisfiable: ScheduleAnyway
          labelSelector:
            matchLabels: {{- include "lib.selectorLabels" . | nindent 14 }}
      containers:
        - name: app
          image: {{ include "lib.image" . }}
          imagePullPolicy: IfNotPresent
          ports:
            - { name: http, containerPort: {{ $s.port }} }
            - { name: management, containerPort: {{ $s.managementPort }} }
          env:
            - { name: JAVA_TOOL_OPTIONS, value: {{ trim (printf "%s %s" $s.javaOpts ($g.extraJavaOpts | default "")) | quote }} }
            - { name: SERVER_PORT, value: {{ $s.port | quote }} }
            # Actuator em porta separada: probes e métricas nunca passam pelo Gateway.
            - { name: MANAGEMENT_SERVER_PORT, value: {{ $s.managementPort | quote }} }
            - { name: MANAGEMENT_ENDPOINTS_WEB_EXPOSURE_INCLUDE, value: "health,info,prometheus" }
            - { name: MANAGEMENT_ENDPOINT_HEALTH_PROBES_ENABLED, value: "true" }
            - { name: LOGGING_STRUCTURED_FORMAT_CONSOLE, value: "ecs" }
            # Só os buckets nos limites dos SLOs e da análise de canary (docs/slo.md). O percentiles-histogram completo
            # (~70 buckets por uri × status) levava o Prometheus a 1 CPU no kind; quem quiser ainda liga no próprio serviço.
            - { name: MANAGEMENT_METRICS_DISTRIBUTION_SLO_HTTP_SERVER_REQUESTS, value: "25ms,50ms,100ms,300ms,500ms,1s" }
            {{- if $g.otlpEndpoint }}
            - { name: MANAGEMENT_OTLP_TRACING_ENDPOINT, value: {{ $g.otlpEndpoint | quote }} }
            - { name: MANAGEMENT_TRACING_SAMPLING_PROBABILITY, value: {{ $g.tracingSamplingProbability | default "0.1" | quote }} }
            {{- else }}
            - { name: MANAGEMENT_TRACING_ENABLED, value: "false" }
            {{- end }}
            {{- range $k, $v := $s.env }}
            {{- /* YAML numérico vira float64 no Helm: 67108864 sairia "6.7108864e+07" e o Spring não converte. */}}
            {{- if and (kindIs "float64" $v) (eq (floor $v) $v) }}{{ $v = int64 $v }}{{ end }}
            - { name: {{ $k }}, value: {{ $v | toString | quote }} }
            {{- end }}
            {{- range $k, $ref := $s.secretEnv }}
            - name: {{ $k }}
              valueFrom: { secretKeyRef: { name: {{ $ref.secret }}, key: {{ $ref.key }} } }
            {{- end }}
          startupProbe: {{- include "lib.probe" (dict "path" "/actuator/health/liveness" "cfg" $s.probes.startup) | nindent 12 }}
          livenessProbe: {{- include "lib.probe" (dict "path" "/actuator/health/liveness" "cfg" $s.probes.liveness) | nindent 12 }}
          readinessProbe: {{- include "lib.probe" (dict "path" "/actuator/health/readiness" "cfg" $s.probes.readiness) | nindent 12 }}
          lifecycle:
            # Dá tempo ao Envoy e ao kube-proxy de tirar o pod dos endpoints antes do graceful shutdown do Spring.
            preStop: { sleep: { seconds: {{ $s.preStopSleepSeconds }} } }
          resources: {{- toYaml $s.resources | nindent 12 }}
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities: { drop: [ALL] }
          volumeMounts:
            - { name: tmp, mountPath: /tmp }
      volumes:
        - name: tmp
          emptyDir: { sizeLimit: {{ $s.tmpSizeLimit }} }
{{- end -}}
