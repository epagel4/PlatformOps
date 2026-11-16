{{/*
Defaults de cada serviço. O values do projeto sobrescreve campo a campo (mergeOverwrite); listas são substituídas.
Defaults genéricos; cada serviço calibra os seus no values do projeto a partir de medição (docs/capacity.md).
*/}}
{{- define "lib.defaults" -}}
port: 8080
managementPort: 8090
replicas: 2
image: {}
javaOpts: "-XX:MaxRAMPercentage=70 -XX:+ExitOnOutOfMemoryError"
resources:
  requests: { cpu: 100m, memory: 384Mi }
  # Limite de CPU alto de propósito: atende à política de "limits obrigatórios" sem estrangular o JIT no startup nem o p99 (CFS throttling).
  limits: { cpu: "2", memory: 512Mi }
env: {}
secretEnv: {}
probes:
  startup: { periodSeconds: 5, failureThreshold: 60 }   # até 5 min: em nó saturado 180 s matava JVMs no meio do boot
  liveness: { periodSeconds: 10, failureThreshold: 3 }
  readiness: { periodSeconds: 5, failureThreshold: 3 }
terminationGracePeriodSeconds: 45
preStopSleepSeconds: 5
autoscaling: { enabled: false, minReplicas: 2, maxReplicas: 4, targetCPUUtilization: 70 }
keda:
  enabled: false
  minReplicas: 1
  maxReplicas: 4
  cpuTrigger: true   # desligue em consumidores cujo idle já é alto relativo ao request (ex.: Kafka Streams)
  kafka: { bootstrapServers: "", consumerGroup: "", topic: "", lagThreshold: "100" }
pdb: { enabled: true }
networkPolicy: { enabled: true, ingressFrom: [], egressTo: [] }
route: {}
tmpSizeLimit: 64Mi
rollout:
  enabled: false
  analysisTemplate: canary-health
  # 10% → 50% → 100%, com pausa para a análise acumular amostras em cada degrau.
  steps:
    - setWeight: 10
    - pause: { duration: 90s }
    - setWeight: 50
    - pause: { duration: 90s }
    - setWeight: 100
{{- end -}}

{{- define "lib.merge" -}}
{{- toYaml (mergeOverwrite (fromYaml (include "lib.defaults" .)) (deepCopy (default dict .svc))) -}}
{{- end -}}
