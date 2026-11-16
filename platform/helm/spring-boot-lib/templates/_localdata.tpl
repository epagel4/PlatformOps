{{/*
Dados locais por projeto, no namespace do projeto (os Secrets ficam junto de quem os usa).
Só para kind: em EKS, localData.*.enabled=false e os values apontam para RDS e ElastiCache.
*/}}
{{- define "lib.localData" -}}
{{- $p := .Values.global.project -}}
{{- $d := .Values.localData | default dict -}}
{{- with $d.postgres }}{{ if .enabled }}
{{- $cluster := printf "%s-pg" $p }}
---
apiVersion: postgresql.cnpg.io/v1
kind: Cluster
metadata:
  name: {{ $cluster }}
  labels: { app.kubernetes.io/part-of: {{ $p }} }
  annotations: { argocd.argoproj.io/sync-wave: "-1" }   # dados antes dos apps (o Argo espera o Cluster ficar Healthy)
spec:
  instances: {{ .instances | default 1 }}
  # Default 180s: no restart do primário o Postgres recusa conexões novas esperando as sessões abertas (pool Hikari) saírem.
  smartShutdownTimeout: 10
  # Instância única local: o isolation check (CNPG >= 1.27) derruba o primário quando o apiserver demora a responder,
  # e aqui não há réplica para assumir (medido na Fase 7: 5 restarts do primário com o kind ocupado). Em RDS não se aplica.
  probes:
    liveness:
      isolationCheck: { enabled: false }
  {{- if .superuser }}
  # Secret <cluster>-superuser: só para migrações que criam papéis (ex.: BYPASSRLS do TenantHub). Em RDS é o usuário master.
  enableSuperuserAccess: true
  {{- end }}
  storage: { size: {{ .storage | default "1Gi" }} }
  resources:
    requests: { cpu: 100m, memory: 192Mi }
    limits: { cpu: "1", memory: 384Mi }
  postgresql:
    parameters: { shared_buffers: 64MB, max_connections: "100" }
  # initdb cria o owner e o Secret <cluster>-app (username, password, jdbc-uri).
  bootstrap:
    initdb: { database: {{ first .databases }}, owner: {{ .owner }} }
{{- range rest .databases }}
---
apiVersion: postgresql.cnpg.io/v1
kind: Database
metadata:
  name: {{ $cluster }}-{{ . }}
  labels: { app.kubernetes.io/part-of: {{ $p }} }
  annotations: { argocd.argoproj.io/sync-wave: "-1" }
spec:
  name: {{ . }}
  owner: {{ $.Values.localData.postgres.owner }}
  cluster: { name: {{ $cluster }} }
{{- end }}
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: {{ $cluster }}
  labels: { app.kubernetes.io/part-of: {{ $p }} }
spec:
  podSelector: { matchLabels: { cnpg.io/cluster: {{ $cluster }} } }
  policyTypes: [Ingress]
  ingress:
    - from: [{ podSelector: {} }]
      ports: [{ port: 5432 }]
    - from: [{ namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: cnpg-system } } }]
      ports: [{ port: 5432 }, { port: 8000 }]
    - from: [{ namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: {{ $.Values.global.observabilityNamespace }} } } }]
      ports: [{ port: 9187 }]
{{- if $.Values.global.serviceMonitor }}
---
apiVersion: monitoring.coreos.com/v1
kind: PodMonitor
metadata:
  name: {{ $cluster }}
  labels: { app.kubernetes.io/part-of: {{ $p }} }
spec:
  selector: { matchLabels: { cnpg.io/cluster: {{ $cluster }} } }
  podMetricsEndpoints: [{ port: metrics }]
{{- end }}
{{- end }}{{ end }}
{{- with $d.valkey }}{{ if .enabled }}
{{- $name := printf "%s-valkey" $p }}
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ $name }}
  labels: { app.kubernetes.io/name: {{ $name }}, app.kubernetes.io/part-of: {{ $p }} }
  annotations: { argocd.argoproj.io/sync-wave: "-1" }
spec:
  replicas: 1
  selector: { matchLabels: { app.kubernetes.io/name: {{ $name }} } }
  template:
    metadata:
      labels: { app.kubernetes.io/name: {{ $name }}, app.kubernetes.io/part-of: {{ $p }} }
    spec:
      automountServiceAccountToken: false
      securityContext: { runAsNonRoot: true, runAsUser: 999, runAsGroup: 999, seccompProfile: { type: RuntimeDefault } }
      containers:
        - name: valkey
          image: {{ .image }}
          # Só cache (a fonte da verdade é o Postgres): sem persistência, LRU nas chaves com TTL.
          args: ["--save", "", "--appendonly", "no", "--maxmemory", "48mb", "--maxmemory-policy", "volatile-lru"]
          ports: [{ name: valkey, containerPort: 6379 }]
          readinessProbe: { tcpSocket: { port: valkey }, periodSeconds: 5 }
          securityContext: { allowPrivilegeEscalation: false, readOnlyRootFilesystem: true, capabilities: { drop: [ALL] } }
          resources: { requests: { cpu: 10m, memory: 32Mi }, limits: { cpu: "500m", memory: 96Mi } }
          volumeMounts: [{ name: data, mountPath: /data }]
      volumes: [{ name: data, emptyDir: { sizeLimit: 16Mi } }]
---
apiVersion: v1
kind: Service
metadata:
  name: {{ $name }}
  labels: { app.kubernetes.io/part-of: {{ $p }} }
spec:
  selector: { app.kubernetes.io/name: {{ $name }} }
  ports: [{ name: valkey, port: 6379, targetPort: valkey }]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: {{ $name }}
  labels: { app.kubernetes.io/part-of: {{ $p }} }
spec:
  podSelector: { matchLabels: { app.kubernetes.io/name: {{ $name }} } }
  policyTypes: [Ingress]
  ingress:
    - from: [{ podSelector: {} }]
      ports: [{ port: 6379 }]
{{- end }}{{ end }}
{{- end -}}
