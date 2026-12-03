{{/*
Expand the name of the chart.
*/}}
{{- define "mobile-id-mock.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Fully qualified name: the release name when it contains the chart name, else <release>-<chart>.
*/}}
{{- define "mobile-id-mock.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Selector labels.
*/}}
{{- define "mobile-id-mock.selectorLabels" -}}
app.kubernetes.io/name: {{ include "mobile-id-mock.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Common labels.
*/}}
{{- define "mobile-id-mock.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{ include "mobile-id-mock.selectorLabels" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Labels of the helm test pod. Its name label is its own and it has none of the selector labels
as a pair: the Service never selects it, and a query for the mock's pods by
app.kubernetes.io/name does not find it.
*/}}
{{- define "mobile-id-mock.testLabels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
app.kubernetes.io/name: {{ printf "%s-test" (include "mobile-id-mock.name" . | trunc 58 | trimSuffix "-") }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: test
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Name of the ServiceAccount the pods run as.
*/}}
{{- define "mobile-id-mock.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "mobile-id-mock.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
The mock's image reference: repository:tag[@digest], the tag being "v" + appVersion when empty.
*/}}
{{- define "mobile-id-mock.image" -}}
{{- $tag := .Values.image.tag | default (printf "v%s" .Chart.AppVersion) -}}
{{- .Values.image.repository }}:{{ $tag }}{{ with .Values.image.digest }}@{{ . }}{{ end }}
{{- end }}

{{/*
The image of the helm test pod: the mock's own reference unless tests.image names another, which
then needs a tag or a digest of its own. No tag is ever guessed.
*/}}
{{- define "mobile-id-mock.testImage" -}}
{{- $image := .Values.tests.image -}}
{{- if $image.repository -}}
{{- if not (or $image.tag $image.digest) -}}
{{- fail "tests.image.tag or tests.image.digest is required when tests.image.repository is set: the chart never falls back to a floating tag. Set one of them, or empty tests.image.repository to use the mock's own image." -}}
{{- end -}}
{{- $image.repository }}{{ with $image.tag }}:{{ . }}{{ end }}{{ with $image.digest }}@{{ . }}{{ end }}
{{- else -}}
{{- if or $image.tag $image.digest -}}
{{- fail "tests.image.tag and tests.image.digest are read only together with tests.image.repository. Set tests.image.repository, or use image.tag and image.digest: the helm test pod follows the mock's image." -}}
{{- end -}}
{{- include "mobile-id-mock.image" . -}}
{{- end -}}
{{- end }}

{{/*
PKI_BASE_URL. Required, and refused when missing: no Service name is guessed.
*/}}
{{- define "mobile-id-mock.pkiBaseUrl" -}}
{{- if not .Values.pki.baseUrl -}}
{{- fail "pki.baseUrl is required: the management API of the ee-eid-test-pki the mock gets its certificates from, for example --set pki.baseUrl=http://<pki service>.<namespace>.svc:8082. The chart has no default for it." -}}
{{- end -}}
{{- .Values.pki.baseUrl -}}
{{- end }}

{{/*
A value as the text of an environment variable. A whole number from a values file arrives as a
float and would print as 1e+06.
*/}}
{{- define "mobile-id-mock.envValue" -}}
{{- if kindIs "float64" . -}}
{{- int64 . -}}
{{- else -}}
{{- . -}}
{{- end -}}
{{- end }}

{{/*
The port the container listens on (PORT). Fixed: the Service port is the one to change.
*/}}
{{- define "mobile-id-mock.containerPort" -}}
8080
{{- end }}

{{/*
The path of the mock's metrics (MockMetrics.PATH). Fixed, like the port.
*/}}
{{- define "mobile-id-mock.metricsPath" -}}
/metrics
{{- end }}

{{/*
The annotations of the mock's pod: podAnnotations and, with metrics.podAnnotations.enabled, the
three a Prometheus without ServiceMonitors finds its targets by. Those three are then the chart's.
*/}}
{{- define "mobile-id-mock.podAnnotations" -}}
{{- $annotations := dict -}}
{{- if .Values.metrics.podAnnotations.enabled -}}
{{- range $key := list "prometheus.io/scrape" "prometheus.io/port" "prometheus.io/path" -}}
{{- if hasKey $.Values.podAnnotations $key -}}
{{- fail (printf "podAnnotations must not set %s while metrics.podAnnotations.enabled is true: the chart sets that annotation itself. Remove it from podAnnotations, or switch metrics.podAnnotations.enabled off and keep your own three." $key) -}}
{{- end -}}
{{- end -}}
{{- $_ := set $annotations "prometheus.io/scrape" "true" -}}
{{- $_ := set $annotations "prometheus.io/port" (include "mobile-id-mock.containerPort" .) -}}
{{- $_ := set $annotations "prometheus.io/path" (include "mobile-id-mock.metricsPath" .) -}}
{{- end -}}
{{- $annotations = merge $annotations .Values.podAnnotations -}}
{{- if $annotations -}}
{{- toYaml $annotations -}}
{{- end -}}
{{- end }}

{{/*
The container's environment: what the chart owns first, then config under the mock's own
variable names, then extraEnv, which may not name a variable set before it.
*/}}
{{- define "mobile-id-mock.env" -}}
{{- $owned := dict "PORT" "the chart (the container port is fixed; change service.port)" "PKI_BASE_URL" "pki.baseUrl" "PKI_CA" "pki.ca" "PKI_TIMEOUT_MS" "pki.timeoutMs" -}}
- name: PORT
  value: {{ include "mobile-id-mock.containerPort" . | quote }}
- name: PKI_BASE_URL
  value: {{ include "mobile-id-mock.pkiBaseUrl" . | quote }}
- name: PKI_CA
  value: {{ .Values.pki.ca | quote }}
- name: PKI_TIMEOUT_MS
  value: {{ include "mobile-id-mock.envValue" .Values.pki.timeoutMs | quote }}
{{- range $name, $value := .Values.config }}
{{- $_ := set $owned $name (printf "config.%s" $name) }}
{{- if not (kindIs "invalid" $value) }}
- name: {{ $name }}
  value: {{ include "mobile-id-mock.envValue" $value | quote }}
{{- end }}
{{- end }}
{{- range .Values.extraEnv }}
{{- if hasKey $owned .name }}
{{- fail (printf "extraEnv must not set %s: that variable is set by %s. Change it there and remove it from extraEnv." .name (get $owned .name)) }}
{{- end }}
{{- end }}
{{- with .Values.extraEnv }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{/*
terminationGracePeriodSeconds, refused when the mock could not finish its stop inside it. The mock
answers its open requests for STOP_TIMEOUT_MS, takes up to 2 seconds more to write the last
answers, and the JVM has to end: 5 seconds on top of the stop timeout. A key removed from config
leaves the mock its own default, which scripts/chart.sh holds equal to the figure here.
*/}}
{{- define "mobile-id-mock.terminationGracePeriodSeconds" -}}
{{- $mockDefaultStopTimeoutMs := 20000 -}}
{{- $stopTimeoutMs := $mockDefaultStopTimeoutMs -}}
{{- if and (hasKey .Values.config "STOP_TIMEOUT_MS") (not (kindIs "invalid" .Values.config.STOP_TIMEOUT_MS)) -}}
{{- $stopTimeoutMs = int64 .Values.config.STOP_TIMEOUT_MS -}}
{{- end -}}
{{- $needed := add (div (add $stopTimeoutMs 999) 1000) 5 -}}
{{- if lt (int64 .Values.terminationGracePeriodSeconds) $needed -}}
{{- fail (printf "terminationGracePeriodSeconds is %d, too short for a stop timeout of %d ms: the mock answers its open status polls for that long and needs 5 seconds more to end. Set terminationGracePeriodSeconds to %d or more, or lower config.STOP_TIMEOUT_MS." (int64 .Values.terminationGracePeriodSeconds) $stopTimeoutMs $needed) -}}
{{- end -}}
{{- .Values.terminationGracePeriodSeconds -}}
{{- end }}

{{/*
The pod-level security context of both pods. Everything but the ids is fixed: the Pod Security
"restricted" profile is not a default that values can weaken.
*/}}
{{- define "mobile-id-mock.podSecurityContext" -}}
runAsNonRoot: true
{{- with .Values.security.runAsUser }}
runAsUser: {{ . }}
{{- end }}
{{- with .Values.security.runAsGroup }}
runAsGroup: {{ . }}
{{- end }}
seccompProfile:
  type: RuntimeDefault
{{- end }}

{{/*
The container-level security context of every container the chart runs.
*/}}
{{- define "mobile-id-mock.containerSecurityContext" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
privileged: false
capabilities:
  drop:
    - ALL
{{- end }}

{{/*
A probe on the health path. Usage: include "mobile-id-mock.probe" (dict "root" $ "probe" .Values.probes.liveness)
*/}}
{{- define "mobile-id-mock.probe" -}}
httpGet:
  path: {{ .root.Values.probes.path }}
  port: http
periodSeconds: {{ .probe.periodSeconds }}
timeoutSeconds: {{ .probe.timeoutSeconds }}
failureThreshold: {{ .probe.failureThreshold }}
{{- end }}
