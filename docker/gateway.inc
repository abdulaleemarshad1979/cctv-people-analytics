# Shared by nginx.conf (HTTP) and nginx-tls.conf (HTTPS): everything inside the server block except listen / TLS.
server_tokens off;
resolver 127.0.0.11 valid=10s ipv6=off;

add_header X-Content-Type-Options "nosniff" always;
add_header X-Frame-Options "DENY" always;
add_header Referrer-Policy "same-origin" always;
add_header Content-Security-Policy "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; media-src 'self' blob:; connect-src 'self'; worker-src 'self' blob:; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none'" always;

# Camera video goes directly from MediaMTX through Nginx. The application
# checks the existing login cookie for each playlist and segment request (and starts the H.264 copy for
# <id>_view). Playlist and segments must come from this one address: MediaMTX ties an HLS session to it.
location = /_hls_auth {
    internal;
    set $auth_upstream http://analytics:5000;
    proxy_pass $auth_upstream/authz;
    proxy_pass_request_body off;
    proxy_read_timeout 30s;   # the first playlist of an H.264 copy waits for its encoder
    proxy_set_header Content-Length "";
    proxy_set_header Cookie $http_cookie;
    proxy_set_header X-Original-URI $request_uri;
}

location ~ ^/hls/(?<hls_path>[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+\.(?:m3u8|mp4))$ {
    auth_request /_hls_auth;
    set $hls_upstream http://mediamtx:8888;
    proxy_pass $hls_upstream/$hls_path$is_args$args;
    proxy_http_version 1.1;
    proxy_buffering off;
    proxy_read_timeout 30s;
    add_header Cache-Control "no-store" always;
    add_header X-Content-Type-Options "nosniff" always;   # a location with its own add_header drops the server-level ones
}

# Password guessing: at most 10 login POSTs a minute per address (the app also locks an address after 5 wrong passwords).
location = /login {
    limit_req zone=login burst=10 nodelay;
    limit_req_status 429;
    set $analytics_upstream http://analytics:5000;
    proxy_pass $analytics_upstream$request_uri;
    proxy_http_version 1.1;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header X-Real-IP $remote_addr;
}

location / {
    set $analytics_upstream http://analytics:5000;
    proxy_pass $analytics_upstream$request_uri;
    proxy_http_version 1.1;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_buffering off;
    proxy_read_timeout 60s;
}
