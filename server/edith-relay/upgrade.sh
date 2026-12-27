#!/usr/bin/env bash
# Upgrade only an existing installation. No key or Funnel changes.
set -euo pipefail
umask 077
cd -- "$(dirname -- "$0")"
[[ $(id -u) == 0 && $(uname -m) == x86_64 ]] || { echo "Utilise sudo sur le serveur Linux x86_64."; exit 1; }
target=/usr/local/lib/edith-relay/edith-relay
[[ -f $target && ! -L $target && -s /etc/edith-relay/mobile && -s /etc/edith-relay/upstream ]]
systemctl is-active --quiet edith-relay
sha256sum --check edith-relay.sha256
backup=$(mktemp "$target.previous.XXXXXXXX")
cp -p "$target" "$backup"
echo "Sauvegarde du relais : $backup"
unit=/etc/systemd/system/edith-relay.service
test -f "$unit"
cp -p "$unit" "$backup.service"
stage=$(mktemp "$target.next.XXXXXXXX")
install -m 755 edith-relay "$stage"
rollback() {
  trap - ERR
  echo "Échec de la mise à jour. Restauration du relais précédent."
  cp -p "$backup" "$stage"
  mv -f "$stage" "$target"
  cp -p "$backup.service" "$unit"
  systemctl daemon-reload
  systemctl restart edith-relay
  exit 1
}
trap rollback ERR
if ! grep -Fxq 'StateDirectory=edith-relay' "$unit"; then
  sed -i '/^\[Service\]$/a StateDirectory=edith-relay\nStateDirectoryMode=0700' "$unit"
  systemctl daemon-reload
fi
mv -f "$stage" "$target"
systemctl restart edith-relay
sleep 2
systemctl is-active --quiet edith-relay
python3 - <<'PY'
from urllib import request, error
import json
from pathlib import Path
client = request.build_opener(request.ProxyHandler({}))
token = Path('/etc/edith-relay/mobile').read_text().strip()
for secret, route, expected in [(False, 'capabilities',401),(True,'capabilities',200),(True,'models',404)]:
    headers = {'Authorization': 'Bearer '+token} if secret else {}
    try:
        with client.open(request.Request('http://127.0.0.1:8643/v1/'+route,headers=headers),timeout=4) as response:
            status = response.status
            if expected == 200 and json.load(response).get('version') != '4.0':
                raise SystemExit(1)
    except error.HTTPError as ex:
        status = ex.code
    if status != expected:
        raise SystemExit(1)
speak = request.Request('http://127.0.0.1:8643/v1/edith/speech',
    data=b'{"text":"Bonjour, test de la voix locale.","speed":1}',
    headers={'Authorization':'Bearer '+token,'Content-Type':'application/json'})
with client.open(speak,timeout=12) as res:
    data = res.read()
    if data[:4] != b'RIFF' or data[8:12] != b'WAVE' or len(data)<1000:
        raise SystemExit('Piper indisponible')
PY
trap - ERR
echo "Relais V4 actif. Clés et publication HTTPS conservées."
