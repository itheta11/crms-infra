{{/*
WP-27 router (nginx) behind oauth2-proxy in sample-signin-signin. Only oauth2-proxy can reach it (127.0.0.1).
/<app>[/<rest>][?q]  ->  http://web.<app>.svc.cluster.local:80/<rest>[?q]   (same as the old ALB ReplacePrefixMatch)
The app name and path come from the RAW request line ($request_uri, not decoded), so /a/../b stays inside app a.
*/}}
{{- define "signInLayer.routerConf" -}}
{{- $s := .Values.signInLayer -}}
{{- $c := $s.cookieName -}}
worker_processes 1;
pid /tmp/nginx.pid;
error_log /dev/stderr warn;
events { worker_connections 1024; }
http {
  client_body_temp_path /tmp/client_temp;
  proxy_temp_path /tmp/proxy_temp;
  fastcgi_temp_path /tmp/fastcgi_temp;
  uwsgi_temp_path /tmp/uwsgi_temp;
  scgi_temp_path /tmp/scgi_temp;
  server_tokens off;
  client_max_body_size 100m;
  # no e-mail addresses, cookies or query strings in the log
  log_format sample-signin '$time_iso8601 app=$app status=$status bytes=$body_bytes_sent seconds=$request_time';
  access_log /dev/stdout sample-signin;
  resolver {{ $s.resolver }} valid=10s ipv6=off;
  resolver_timeout 3s;

  map $request_uri $app {
    "~^/(?<appname>[a-z][a-z0-9-]{1,28}[a-z0-9])(?:[/?]|$)" $appname;
    default "";
  }
  map $request_uri $app_rest {
    "~^/[a-z][a-z0-9-]{1,28}[a-z0-9](?<rest>/[^?]*)" $rest;
    default "/";
  }
  map $http_upgrade $connection_upgrade {
    default upgrade;
    "" "";
  }
  # The app never sees the sign-in cookie ({{ $c }}, {{ $c }}_0.., {{ $c }}_csrf): one cookie per step.
  map $http_cookie $cookie_1 { "~^(?<ca1>(?:.*;)?\s*){{ $c }}[^=;]*=[^;]*(?:;\s*)?(?<cb1>.*)$" "$ca1$cb1"; default $http_cookie; }
  map $cookie_1 $cookie_2 { "~^(?<ca2>(?:.*;)?\s*){{ $c }}[^=;]*=[^;]*(?:;\s*)?(?<cb2>.*)$" "$ca2$cb2"; default $cookie_1; }
  map $cookie_2 $cookie_3 { "~^(?<ca3>(?:.*;)?\s*){{ $c }}[^=;]*=[^;]*(?:;\s*)?(?<cb3>.*)$" "$ca3$cb3"; default $cookie_2; }
  map $cookie_3 $cookie_4 { "~^(?<ca4>(?:.*;)?\s*){{ $c }}[^=;]*=[^;]*(?:;\s*)?(?<cb4>.*)$" "$ca4$cb4"; default $cookie_3; }
  map $cookie_4 $cookie_5 { "~^(?<ca5>(?:.*;)?\s*){{ $c }}[^=;]*=[^;]*(?:;\s*)?(?<cb5>.*)$" "$ca5$cb5"; default $cookie_4; }
  map $cookie_5 $cookie_6 { "~^(?<ca6>(?:.*;)?\s*){{ $c }}[^=;]*=[^;]*(?:;\s*)?(?<cb6>.*)$" "$ca6$cb6"; default $cookie_5; }
  map $cookie_6 $app_cookie { "~{{ $c }}" ""; default $cookie_6; } # more than 6: drop all cookies (fail safe)

  server {
    listen 127.0.0.1:8080;
    location / {
      if ($app = "") {
        return 404 "There is no app at this address. Apps live at https://$host/<app-name>\n";
      }
      proxy_pass http://web.$app.svc.cluster.local:80$app_rest$is_args$args;
      proxy_http_version 1.1;
      proxy_set_header Host $host;
      proxy_set_header Upgrade $http_upgrade;
      proxy_set_header Connection $connection_upgrade;
      proxy_set_header Cookie $app_cookie;
      proxy_set_header X-Forwarded-Prefix /$app;
      proxy_set_header X-Forwarded-Proto https;
      proxy_set_header X-Forwarded-Host $host;
      # X-Forwarded-Email / -User / -Preferred-Username / -Groups: set by oauth2-proxy (client copies removed there).
      # Anything else that looks like identity or a token is removed here:
      proxy_set_header X-Forwarded-Access-Token "";
      proxy_set_header X-Auth-Request-User "";
      proxy_set_header X-Auth-Request-Email "";
      proxy_set_header X-Auth-Request-Preferred-Username "";
      proxy_set_header X-Auth-Request-Groups "";
      proxy_set_header X-Auth-Request-Access-Token "";
      proxy_set_header X-Amzn-Oidc-Data "";
      proxy_set_header X-Amzn-Oidc-Identity "";
      proxy_set_header X-Amzn-Oidc-Accesstoken "";
      proxy_connect_timeout 5s;
      proxy_read_timeout 300s;
      proxy_request_buffering off;
      error_page 502 503 504 = @unavailable;
    }
    location @unavailable {
      default_type text/plain;
      {{- /* RECONSTRUCTED: the end of the next message (after "Try again in a") was cut off in the photo. */}}
      return 502 "This app is not available right now (not running yet, or it has not asked for corporate sign-in). Try again in a few minutes.\n";
    }
  }
}
{{- end -}}
