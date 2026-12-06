#!/bin/sh
set -eu
cd "$(dirname "$0")"
docker compose config -q
for attempt in 1 2 3; do
    if sh start-web.sh; then break; fi
    if [ "$attempt" = 3 ]; then exit 1; fi
    sleep 15
done
for role in zlibrary weread dropbox; do
    docker compose up -d "$role"
done
docker compose ps
docker compose exec -T web python3 - <<'PY'
import time
from urllib.request import urlopen
for role in ('web', 'zlibrary', 'weread', 'dropbox'):
    for attempt in range(15):
        try:
            with urlopen(f'http://{role}:8000/health', timeout=3) as r:
                if r.read().strip() != b'ok':
                    raise ValueError('unexpected health response')
            print(role, 'OK')
            break
        except (OSError, ValueError):
            if attempt == 14:
                raise
            time.sleep(2)
PY
curl -fsS --max-time 5 http://127.0.0.1:8080/health
