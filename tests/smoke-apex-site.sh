#!/bin/sh
# Runs isolated HTTP and HTTPS integration checks against a built website image.
set -eu
image=${1:?Usage: tests/smoke-apex-site.sh WEBSITE_IMAGE}
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
network="apex-routing-test-$$"
site="apex-site-test-$$"
router="apex-router-test-$$"
cleanup() {
  docker rm -f "$router" "$site" >/dev/null 2>&1 || true
  docker network rm "$network" >/dev/null 2>&1 || true
  rm -rf "$tmp"
}
trap cleanup EXIT HUP INT TERM
mkdir -p "$tmp/certbot/www/.well-known/acme-challenge" "$tmp/certbot/conf/live/apexvoid.net"
printf 'test-token\n' > "$tmp/certbot/www/.well-known/acme-challenge/test-token"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=apexvoid.net \
  -keyout "$tmp/certbot/conf/live/apexvoid.net/privkey.pem" \
  -out "$tmp/certbot/conf/live/apexvoid.net/fullchain.pem" >/dev/null 2>&1
chmod -R a+rX "$tmp/certbot"
docker network create "$network" >/dev/null
docker run -d --name "$site" --network "$network" --network-alias apexvoid-web "$image" >/dev/null
start_router() {
  template=$1
  docker run -d --name "$router" --network "$network" -p 127.0.0.1::80 -p 127.0.0.1::443 \
    -e 'NGINX_ENVSUBST_FILTER=^(VOID_OCCULT_HOST|VOID_OCCULT_LOCAL_HOST|FATE_HOST|TRADING_HOST|LEDGER_HOST|PHOTOBOOTH_HOST|REFAULT_HOST|VOID_OCCULT_CERT_NAME)$' \
    -e VOID_OCCULT_HOST=apexvoid.net -e VOID_OCCULT_LOCAL_HOST=void-occult.localhost \
    -e FATE_HOST=fate.apexvoid.net -e TRADING_HOST=trading.apexvoid.net \
    -e LEDGER_HOST=ledger.apexvoid.net -e PHOTOBOOTH_HOST=photobooth.apexvoid.net \
    -e REFAULT_HOST=refaultlab.apexvoid.net \
    -e VOID_OCCULT_CERT_NAME=apexvoid.net \
    -v "$root/deployment-template/nginx/nginx.conf:/etc/nginx/nginx.conf:ro" \
    -v "$root/deployment-template/nginx/includes:/etc/nginx/includes:ro" \
    -v "$root/deployment-template/nginx/templates/$template:/etc/nginx/templates/routes.conf.template:ro" \
    -v "$tmp/certbot/www:/var/www/certbot:ro" \
    -v "$tmp/certbot/conf:/etc/letsencrypt:ro" nginx:1.31.11-alpine >/dev/null
  http_port=$(docker port "$router" 80/tcp | sed 's/.*://')
  https_port=$(docker port "$router" 443/tcp | sed 's/.*://')
  i=0
  until curl -fsS -H 'Host: apexvoid.net' "http://127.0.0.1:$http_port/_routing/health" >/dev/null 2>&1; do
    i=$((i+1)); if [ "$i" -ge 30 ]; then docker logs "$router"; exit 1; fi
    sleep 1
  done
}
check_status() {
  expected=$1; shift
  actual=$(curl -ksS -o "$tmp/body" -w '%{http_code}' "$@")
  if [ "$actual" != "$expected" ]; then echo "Expected HTTP $expected, got $actual" >&2; cat "$tmp/body" >&2; exit 1; fi
}
start_router routes.conf.template
base="http://127.0.0.1:$http_port"
check_status 200 -H 'Host: apexvoid.net' "$base/"
grep -q 'Beyond Boundaries' "$tmp/body"
grep -q 'https://apexvoid.net/' "$tmp/body"
if grep -q 'noindex' "$tmp/body"; then echo 'Website image is not a production build' >&2; exit 1; fi
check_status 200 -H 'Host: apexvoid.net' "$base/robots.txt"
grep -q 'Sitemap: https://apexvoid.net/sitemap-index.xml' "$tmp/body"
check_status 200 -H 'Host: apexvoid.net' "$base/products/"
check_status 404 -H 'Host: apexvoid.net' "$base/missing-page/"
check_status 200 -H 'Host: apexvoid.net' "$base/.well-known/acme-challenge/test-token"
grep -q 'test-token' "$tmp/body"
check_status 404 -H 'Host: unknown.example' "$base/"
# An unavailable website must not make the routing health endpoint fail.
docker stop "$site" >/dev/null
check_status 502 -H 'Host: apexvoid.net' "$base/"
check_status 200 -H 'Host: apexvoid.net' "$base/_routing/health"
docker start "$site" >/dev/null
docker rm -f "$router" >/dev/null
start_router routes-tls.conf.template
base="http://127.0.0.1:$http_port"
check_status 301 -H 'Host: apexvoid.net' "$base/products/?test=1"
curl -sSI -H 'Host: apexvoid.net' "$base/products/?test=1" | tr -d '\r' | grep -qi '^location: https://apexvoid.net/products/?test=1$'
check_status 200 -H 'Host: apexvoid.net' "$base/.well-known/acme-challenge/test-token"
secure="https://127.0.0.1:$https_port"
check_status 200 -H 'Host: apexvoid.net' "$secure/"
grep -q 'Beyond Boundaries' "$tmp/body"
check_status 200 -H 'Host: apexvoid.net' "$secure/products/"
check_status 404 -H 'Host: apexvoid.net' "$secure/missing-page/"
check_status 200 -H 'Host: apexvoid.net' "$secure/_routing/health"
headers=$(curl -ksSI -H 'Host: apexvoid.net' "$secure/")
printf '%s\n' "$headers" | tr -d '\r' | grep -qi '^strict-transport-security:'
printf '%s\n' "$headers" | tr -d '\r' | grep -qi '^x-frame-options: DENY$'
printf '%s\n' "$headers" | tr -d '\r' | grep -qi '^content-security-policy:'
echo 'Apex website routing smoke checks passed.'
