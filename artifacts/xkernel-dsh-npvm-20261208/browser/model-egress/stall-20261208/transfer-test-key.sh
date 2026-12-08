#!/system/bin/sh
# One connection, private TAP address, cryptographically random request path.
set -eu
nonce=$1
IFS= read -r request || exit 1
cr=$(printf '\r')
while IFS= read -r header; do
    case "$header" in ''|"$cr") break ;; esac
done
case "$request" in
    "GET /$nonce HTTP/1."*) ;;
    *) printf 'HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n'; exit 1 ;;
esac
key=$(grep -oE 'sk-[A-Za-z0-9_-]{16,128}' /storage/emulated/0/key.txt | sort -u)
set -- $key
test "$#" -eq 1
printf 'HTTP/1.1 200 OK\r\nCache-Control: no-store\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s' "${#1}" "$1"
