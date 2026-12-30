{{- define "edge.policies" -}}
{{- $sites := dict -}}
{{- $result := dict -}}
{{- range $project, $yaml := .Values.projects -}}
  {{- $app := fromYaml $yaml -}}
  {{- $cf := required (printf "%s: cloudfront required" $project) $app.cloudfront -}}
  {{- $security := $cf.security -}}
  {{- if or (not (has $security.profile (list "web" "api"))) (not (kindIs "bool" $cf.cache.enabled)) -}}
    {{- fail (printf "%s: invalid security.profile or cache.enabled" $project) -}}
  {{- end -}}
  {{- if or (not (kindIs "slice" $security.blockedUserAgents)) (not (hasKey $.Values.wafProfiles $security.wafProfile)) -}}
    {{- fail (printf "%s: invalid blockedUserAgents or wafProfile" $project) -}}
  {{- end -}}
  {{- range $ua := $security.blockedUserAgents -}}
    {{- if not (regexMatch "^[A-Za-z0-9._/-]{3,64}$" $ua) }}{{ fail "invalid user-agent token" }}{{ end -}}
  {{- end -}}
  {{- if and $cf.cache.enabled (or (ne $security.profile "web") (not (deepEqual $cf.cache.paths (list "/_next/static/*")))) -}}
    {{- fail (printf "%s: only public Next.js static assets can be cached" $project) -}}
  {{- end -}}
  {{- range $host := $app.route.hostnames -}}
    {{- if hasKey $sites $host }}{{ fail (printf "duplicate host %s" $host) }}{{ end -}}
    {{- $_ := set $sites $host $cf -}}
  {{- end -}}
{{- end -}}
{{- range $domain, $dist := .Values.distributions -}}
  {{- $members := dict -}}
  {{- $profile := "" -}}
  {{- range $host := $dist.hosts -}}
    {{- $site := required (printf "missing host %s" $host) (get $sites $host) -}}
    {{- if and $profile (ne $profile $site.security.wafProfile) }}{{ fail (printf "%s: shared ACL profiles must match" $domain) }}{{ end -}}
    {{- $profile = $site.security.wafProfile -}}
    {{- $_ := set $members $host $site -}}
    {{- $_ := unset $sites $host -}}
  {{- end -}}
  {{- $_ := set $result $domain (dict "id" $dist.id "sites" $members "profile" $profile "webACL" $dist.webACL) -}}
{{- end -}}
{{- if $sites }}{{ fail "unassigned host" }}{{ end -}}
{{- toJson $result -}}
{{- end -}}
