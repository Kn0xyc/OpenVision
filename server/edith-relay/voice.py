"""Piper FR. Only the authenticated relay calls this loopback service."""
import io
import json
import sys
import wave
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from piper import PiperVoice, SynthesisConfig

model = PiperVoice.load(str(Path(__file__).with_name("siwis.onnx")), use_cuda=False)


def render(text, speed):
    if not isinstance(text, str) or not text.strip() or len(text) > 900 or not 0.82 <= speed <= 1.18:
        raise ValueError()
    buf = io.BytesIO()
    with wave.open(buf, "wb") as out:
        model.synthesize_wav(text, out, syn_config=SynthesisConfig(length_scale=1 / speed))
    data = buf.getvalue()
    if not 44 < len(data) <= 6 * 1024 * 1024:
        raise ValueError()
    return data


class Voice(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_POST(self):
        try:
            self.connection.settimeout(4)
            n = int(self.headers.get("Content-Length", 0))
            if self.path != "/voice" or not 0 < n <= 8192 or self.headers.get("Origin"):
                raise ValueError()
            body = json.loads(self.rfile.read(n))
            data = render(body["text"], float(body["speed"]))
        except Exception:
            self.send_error(400)
            return
        self.send_response(200)
        self.send_header("Content-Type", "audio/wav")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


if __name__ == "__main__":
    if "--test" in sys.argv:
        audio = render("Bonjour, c’est Édith. J’ai terminé l’analyse des deux écrans.", 1.0)
        with wave.open(io.BytesIO(audio)) as clip:
            assert clip.getnframes() > 10000 and clip.getnchannels() == 1
            print("Piper FR OK", clip.getframerate(), len(audio))
    else:
        HTTPServer(("127.0.0.1", 18645), Voice).serve_forever()
