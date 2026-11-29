import array
import importlib.util
import io
from pathlib import Path
import unittest
import wave

spec = importlib.util.spec_from_file_location("whistle_server", Path(__file__).with_name("whistle-server.py"))
server = importlib.util.module_from_spec(spec)
spec.loader.exec_module(server)


def wav(seconds=1, rate=16000):
    data = io.BytesIO()
    with wave.open(data, "wb") as output:
        output.setnchannels(1)
        output.setsampwidth(2)
        output.setframerate(rate)
        output.writeframes(b"\0\0" * rate * seconds)
    return data.getvalue()


class Tests(unittest.TestCase):
    def test_wav(self):
        self.assertEqual(len(server.decode_wav(wav())), 16000)
        for data in [wav(rate=8000), wav(seconds=66), b"invalid", wav()[:-2]]:
            with self.assertRaises(ValueError):
                server.decode_wav(data)

    def test_merge(self):
        self.assertEqual(server.merge_overlap("Hello, world. This is", "this is a test."), "Hello, world. This is a test.")
        self.assertEqual(server.merge_overlap("one two", "three four"), "one two three four")
        self.assertEqual(server.merge_overlap("", "hello"), "hello")
        repeated = "And so my fellow Americans ask not what your country can do for you ask what you can do for your country"
        self.assertEqual(server.merge_overlap(repeated, repeated), repeated + " " + repeated)

    def test_multipart(self):
        body = (b'--test\r\nContent-Disposition: form-data; name="file"; filename="a.wav"\r\n'
                b'Content-Type: audio/wav\r\n\r\n' + wav() + b'\r\n--test--\r\n')
        audio, language = server.parse_upload("multipart/form-data; boundary=test", body)
        self.assertEqual((len(audio), language), (16000, "en"))
        with self.assertRaises(ValueError):
            server.parse_upload("application/json", body)
        with self.assertRaises(ValueError):
            server.parse_upload("multipart/form-data; boundary=wrong", body)

    def test_chunk_coverage(self):
        class FakeLib:
            def __init__(self):
                self.chunks = []

            def needle_transcribe(self, samples, size, language, hints, count, output, capacity):
                self.chunks.append((samples[0], samples[size - 1], size))
                output.value = b'{"text":"a test"}'
                return 2

        engine = object.__new__(server.Engine)
        engine.lib = FakeLib()
        audio = array.array("f", range(60 * server.RATE))
        engine.transcribe(audio, "en")
        chunks = engine.lib.chunks
        self.assertEqual(len(chunks), 3)
        self.assertEqual(chunks[0][0], 0)
        self.assertEqual(chunks[-1][1], len(audio) - 1)
        self.assertTrue(all(size <= 28 * server.RATE for _, _, size in chunks))
        self.assertEqual(chunks[1][0], 26 * server.RATE)
        self.assertEqual(chunks[2][0], 52 * server.RATE)


if __name__ == "__main__":
    unittest.main()
