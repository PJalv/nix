"""Loopback-only OpenAI transcription adapter for Needle 3.1 / Whistle."""
import argparse
import array
import ctypes
from email import policy
from email.parser import BytesParser
from http.server import BaseHTTPRequestHandler, HTTPServer
import io
import json
from pathlib import Path
import re
import sys
import time
import wave

RATE = 16000
MAX_SECONDS = 65
LANGUAGES = {"en", "de", "fr", "es", "it", "nl", "pl", "auto"}


def decode_wav(data):
    try:
        with wave.open(io.BytesIO(data)) as wav:
            if (wav.getframerate(), wav.getnchannels(), wav.getsampwidth()) != (RATE, 1, 2):
                raise ValueError("Expected mono 16 kHz PCM16 WAV")
            frames = wav.getnframes()
            if not 0 < frames <= RATE * MAX_SECONDS:
                raise ValueError("Audio must be between 0 and 65 seconds")
            raw = wav.readframes(frames)
            if len(raw) != frames * 2:
                raise ValueError("Truncated WAV")
    except (wave.Error, EOFError) as exc:
        raise ValueError("Invalid WAV") from exc
    pcm = array.array("h", raw)
    if sys.byteorder != "little":
        pcm.byteswap()
    return array.array("f", (value / 32768 for value in pcm))


def merge_overlap(previous, current):
    left, right = previous.split(), current.split()
    normalize = lambda word: re.sub(r"[^\w]", "", word).casefold()
    # Two seconds of overlap cannot contain an entire repeated sentence.
    for size in range(min(12, len(left), len(right)), 0, -1):
        a = [normalize(word) for word in left[-size:]]
        b = [normalize(word) for word in right[:size]]
        if a == b and any(a):
            return " ".join(left + right[size:])
    # Keep uncertain words rather than silently dropping speech.
    return " ".join(left + right)


class Engine:
    def __init__(self, library, model):
        self.lib = ctypes.CDLL(library)
        self.lib.needle_load.argtypes = [ctypes.c_char_p, ctypes.c_uint64]
        self.lib.needle_load.restype = ctypes.c_int
        self.lib.needle_last_error.restype = ctypes.c_char_p
        self.lib.needle_transcribe.argtypes = [
            ctypes.POINTER(ctypes.c_float), ctypes.c_int, ctypes.c_char_p,
            ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_int,
        ]
        self.lib.needle_transcribe.restype = ctypes.c_int
        self.weights = Path(model).read_bytes()
        if self.lib.needle_load(self.weights, len(self.weights)) < 0:
            raise RuntimeError(self.lib.needle_last_error().decode())

    def transcribe(self, audio, language):
        text = ""
        chunks = 0
        # 28-second windows leave room below the engine's 30-second ceiling.
        for start in range(0, len(audio), 26 * RATE):
            chunk = audio[start:start + 28 * RATE]
            samples = (ctypes.c_float * len(chunk)).from_buffer(chunk)
            output = ctypes.create_string_buffer(1 << 18)
            result = self.lib.needle_transcribe(
                samples, len(chunk), None if language == "auto" else language.encode(),
                None, 0, output, len(output),
            )
            if result < 0:
                raise RuntimeError(self.lib.needle_last_error().decode())
            current = json.loads(output.value)["text"].strip()
            text = merge_overlap(text, current) if chunks else current
            chunks += 1
            if start + len(chunk) >= len(audio):
                break
        return text, chunks


def parse_upload(content_type, body):
    if not content_type.lower().startswith("multipart/form-data;"):
        raise ValueError("Expected multipart/form-data")
    message = BytesParser(policy=policy.default).parsebytes(
        b"Content-Type: " + content_type.encode("ascii") + b"\r\nMIME-Version: 1.0\r\n\r\n" + body
    )
    if not message.is_multipart():
        raise ValueError("Invalid multipart body")
    fields = {}
    for part in message.iter_parts():
        name = part.get_param("name", header="content-disposition")
        if name in fields:
            raise ValueError("Duplicate field")
        fields[name] = part.get_payload(decode=True)
    if "file" not in fields:
        raise ValueError("Missing file")
    language = fields.get("language", b"en").decode().lower()
    if language not in LANGUAGES:
        raise ValueError("Unsupported language")
    if fields.get("model", b"whistle") != b"whistle":
        raise ValueError("Model must be whistle")
    if fields.get("response_format", b"json") != b"json":
        raise ValueError("Only JSON responses are supported")
    return decode_wav(fields["file"]), language


class Handler(BaseHTTPRequestHandler):
    def reply(self, status, value):
        data = json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        self.reply(200 if self.path == "/health" else 404,
                   {"ready": self.path == "/health", "model": "whistle"})

    def do_POST(self):
        if self.path != "/v1/audio/transcriptions":
            self.reply(404, {"error": "Unknown endpoint"})
            return
        self.connection.settimeout(10)
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if not 0 < length <= RATE * MAX_SECONDS * 2 + 65536:
                raise ValueError("Invalid upload size")
            body = self.rfile.read(length)
            if len(body) != length:
                raise ValueError("Incomplete upload")
            audio, language = parse_upload(self.headers.get("Content-Type", ""), body)
        except (ValueError, UnicodeError, OSError) as exc:
            self.reply(400, {"error": str(exc)})
            return
        started = time.monotonic()
        try:
            text, chunks = self.server.engine.transcribe(audio, language)
            self.reply(200, {"text": text})
            # Do not log audio or dictated text.
            print(f"Transcribed {len(audio) / RATE:.2f}s in {time.monotonic() - started:.3f}s, {chunks} chunks", flush=True)
        except Exception:
            print("Whistle inference failed", file=sys.stderr, flush=True)
            self.reply(500, {"error": "Whistle inference failed; check service or switch to Whisper"})


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--library", required=True)
    parser.add_argument("--model", required=True)
    parser.add_argument("--port", type=int, default=8178)
    args = parser.parse_args()
    engine = Engine(args.library, args.model)
    # Serial requests protect the engine's global model state.
    server = HTTPServer(("127.0.0.1", args.port), Handler)
    server.engine = engine
    print(f"Whistle ready on 127.0.0.1:{args.port}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
