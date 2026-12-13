{{/* Resource name: the release name, so two releases do not collide. */}}
{{- define "webterm.name" -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "webterm.labels" -}}
app.kubernetes.io/name: webterm
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{/* Image reference: a digest wins over the tag. */}}
{{- define "webterm.image" -}}
{{- if .Values.image.digest -}}
{{ .Values.image.repository }}@{{ .Values.image.digest }}
{{- else -}}
{{ .Values.image.repository }}:{{ .Values.image.tag }}
{{- end -}}
{{- end -}}
