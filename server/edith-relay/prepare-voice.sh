#!/usr/bin/env bash
# First installation only. No change to Hermes or to the current relay.
set -euo pipefail
cd -- "$(dirname -- "$0")"
test "$(id -u)" = 0
test "$(uname -m)" = x86_64
dest=/usr/local/lib/edith-voice
unit=/etc/systemd/system/edith-voice.service
if [[ -e "$dest" || -e "$unit" ]] || ss -H -ltn 'sport = :18645' | grep -q .; then
  echo 'Installation ou port déjà présent. Vérifier avant toute modification.'
  exit 1
fi
umask 022
mkdir -m 755 "$dest"
trap 'echo "Échec de préparation. Relais inchangé. Examiner $dest avant de reprendre."' ERR
python3 -m venv "$dest/env"
"$dest/env/bin/python" -m pip install --no-cache-dir --only-binary=:all: piper-tts==1.4.2
url=https://huggingface.co/rhasspy/piper-voices/resolve/6992629d6fdfcf57cbf19cae34e747a532a390f6/fr/fr_FR/siwis/medium
for suffix in .onnx .onnx.json; do
  curl -fsSL --proto '=https' --proto-redir '=https' --retry 2 "$url/fr_FR-siwis-medium$suffix" -o "$dest/siwis$suffix"
done
(cd "$dest" && sha256sum -c - <<'HASH'
b1d946fd68d0347155fa59bce0a018924abbef3c1561181db45ca463d83963ef  siwis.onnx
3b3efdbcdcae930c40d8255527170ec5c87bf05e510b67f53d75fd028df40f43  siwis.onnx.json
HASH
)
install -m 644 voice.py "$dest/voice.py"
"$dest/env/bin/python" -I -B "$dest/voice.py" --test
install -m 644 edith-voice.service "$unit"
systemctl daemon-reload
systemctl enable --now edith-voice
for i in {1..20}; do
  if curl -fsS --max-time 8 -H 'Content-Type: application/json' --data '{"text":"Bonjour","speed":1}' http://127.0.0.1:18645/voice -o /dev/null; then
    echo 'Piper SIWIS prêt en local.'
    exit 0
  fi
  sleep 1
done
exit 1
