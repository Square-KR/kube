{{- define "edge.validateSite" -}}
{{- $security := .site.security -}}
{{- $cache := .site.cache -}}
{{- if not (has $security.profile (list "web" "api")) -}}
  {{- fail (printf "%s: security.profile must be web or api" .project) -}}
{{- end -}}
{{- if not (hasKey .profiles $security.wafProfile) -}}
  {{- fail (printf "%s: unknown security.wafProfile" .project) -}}
{{- end -}}
{{- if not (kindIs "slice" $security.blockedUserAgents) -}}
  {{- fail (printf "%s: security.blockedUserAgents must be a list" .project) -}}
{{- end -}}
{{- range $ua := $security.blockedUserAgents -}}
  {{- if not (regexMatch "^[A-Za-z0-9._/-]{3,64}$" $ua) -}}
    {{- fail (printf "%s: invalid user-agent token" $.project) -}}
  {{- end -}}
{{- end -}}
{{- if not (kindIs "bool" $cache.enabled) -}}
  {{- fail (printf "%s: cache.enabled must be a boolean" .project) -}}
{{- end -}}
{{- if $cache.enabled -}}
  {{- if or (ne $security.profile "web") (not (deepEqual $cache.paths (list "/_next/static/*"))) -}}
    {{- fail (printf "%s: only public Next.js static assets can be cached" .project) -}}
  {{- end -}}
{{- end -}}
{{- end -}}

{{- define "edge.policies" -}}
{{- $sites := dict -}}
{{- range $project, $yaml := .Values.projects -}}
  {{- $app := fromYaml $yaml -}}
  {{- $site := required (printf "%s: cloudfront required" $project) $app.cloudfront -}}
  {{- include "edge.validateSite" (dict "project" $project "site" $site "profiles" $.Values.wafProfiles) -}}
  {{- range $host := $app.route.hostnames -}}
    {{- if hasKey $sites $host }}{{ fail (printf "duplicate host %s" $host) }}{{ end -}}
    {{- $_ := set $sites $host $site -}}
  {{- end -}}
{{- end -}}

{{- $result := dict -}}
{{- range $domain, $dist := .Values.distributions -}}
  {{- $members := dict -}}
  {{- $profile := "" -}}
  {{- range $host := $dist.hosts -}}
    {{- $site := required (printf "missing host %s" $host) (get $sites $host) -}}
    {{- if and $profile (ne $profile $site.security.wafProfile) -}}
      {{- fail (printf "%s: shared ACL profiles must match" $domain) -}}
    {{- end -}}
    {{- $profile = $site.security.wafProfile -}}
    {{- $_ := set $members $host $site -}}
    {{- $_ := unset $sites $host -}}
  {{- end -}}
  {{- $_ := set $result $domain (dict "id" $dist.id "sites" $members "profile" $profile "webACL" $dist.webACL) -}}
{{- end -}}
{{- if $sites }}{{ fail (printf "unassigned hosts: %s" (keys $sites | sortAlpha | join ", ")) }}{{ end -}}
{{- toJson $result -}}
{{- end -}}
