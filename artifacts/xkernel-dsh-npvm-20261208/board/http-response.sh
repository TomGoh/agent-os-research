#!/system/bin/sh
set -eu

IFS= read -r request || exit 1
cr=$(printf '\r')
while IFS= read -r header; do
    case "$header" in
        ''|"$cr") break ;;
    esac
done

case "$request" in
    'GET /xkernel-arm64-smoke HTTP/'*)
        body=xkernel-arm64-tcp-ok
        printf 'HTTP/1.1 200 OK\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s' "${#body}" "$body"
        ;;
    *) printf 'HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n' ;;
esac
