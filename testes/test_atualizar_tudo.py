# Copyright (c) 2026 Leomar Leite (ruas-leves).
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at
# https://mozilla.org/MPL/2.0/.
"""Testes da atualização de ponta a ponta, com pastas e um servidor local inventados.

    python -m unittest discover -s testes
"""

import functools
import hashlib
import http.server
import json
import os
import sys
import tempfile
import threading
import unittest
import zipfile

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "ferramentas"))

import atualizar_tudo as tudo  # noqa: E402


def city(streets, payload=b"x"):
    return {"bytes": len(payload), "streets": streets, "sha256": hashlib.sha256(payload).hexdigest(),
            "generatedAt": "2026-12-01T00:00:00Z"}


def write_output(folder, payloads, index_text=b'{"version":1}\n'):
    """Uma pasta de saída mínima: um estado, os municípios, o índice geral e a assinatura."""
    os.makedirs(os.path.join(folder, "estados"), exist_ok=True)
    cities = {}
    for code, payload in payloads.items():
        with open(os.path.join(folder, f"{code}.ruas.gz"), "wb") as f:
            f.write(payload)
        cities[code] = city(1, payload)
    with open(os.path.join(folder, "estados", "TO.json"), "w", encoding="utf-8") as f:
        json.dump({"uf": "TO", "cities": cities}, f)
    with open(os.path.join(folder, "indice.json"), "wb") as f:
        f.write(index_text)
    with open(os.path.join(folder, "indice.json.sig"), "w", encoding="utf-8") as f:
        f.write("v1.assinatura\n")


class Compare(unittest.TestCase):
    def test_new_changed_removed_and_lost(self):
        before = {"1": city(100, b"a"), "2": city(100, b"b"), "3": city(100, b"c"), "4": city(10, b"d")}
        after = {"1": city(100, b"a"), "2": city(90, b"B"), "3": city(50, b"C"), "5": city(7, b"e")}
        diff = tudo.compare(before, after)
        self.assertEqual(diff["new"], ["5"])
        self.assertEqual(diff["removed"], ["4"])
        self.assertEqual(diff["changed"], ["2", "3"])
        self.assertEqual(diff["lost"], ["3"])  # 90 é 90% de 100; 50 é só 50%

    def test_summary_flags_attention(self):
        before = {"1": city(100, b"a"), "2": city(100, b"b")}
        after = {"1": city(10, b"A")}
        self.assertTrue(tudo.summary(before, after, tudo.compare(before, after)))
        self.assertFalse(tudo.summary(before, before, tudo.compare(before, before)))


class Domain(unittest.TestCase):
    def test_reads_domain_from_commented_config(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "wrangler.jsonc")
            with open(path, "w", encoding="utf-8") as f:
                f.write('// comentário\n{\n  "routes": [{ "pattern": "mapas.exemplo", "custom_domain": true }]\n}\n')
            self.assertEqual(tudo.read_domain(path), "mapas.exemplo")


class Assemble(unittest.TestCase):
    def test_keeps_previous_version_and_rolls_back(self):
        with tempfile.TemporaryDirectory() as base:
            old, new, root = (os.path.join(base, n) for n in ("old", "new", "root"))
            write_output(old, {"1": b"velho"}, b'{"v":"velho"}\n')
            write_output(new, {"1": b"novo"}, b'{"v":"novo"}\n')
            tudo.assemble(old, root)
            tudo.assemble(new, root)
            v1 = os.path.join(root, "publicacao", "v1")
            self.assertEqual(open(os.path.join(v1, "1.ruas.gz"), "rb").read(), b"novo")
            self.assertEqual(open(os.path.join(root, "anterior-v1", "1.ruas.gz"), "rb").read(), b"velho")
            self.assertTrue(os.path.isfile(os.path.join(root, "publicacao", "_headers")))
            # montar de novo a mesma versão não estraga a cópia para voltar
            tudo.assemble(new, root)
            self.assertEqual(open(os.path.join(root, "anterior-v1", "1.ruas.gz"), "rb").read(), b"velho")
            tudo.rollback(root)
            self.assertEqual(open(os.path.join(v1, "1.ruas.gz"), "rb").read(), b"velho")

    def test_package_has_files_at_the_root(self):
        with tempfile.TemporaryDirectory() as base:
            out = os.path.join(base, "out")
            write_output(out, {"1": b"abc"})
            path, digest = tudo.make_package(out, base)
            with zipfile.ZipFile(path) as pack:
                names = pack.namelist()
            self.assertIn("1.ruas.gz", names)
            self.assertIn("estados/TO.json", names)
            self.assertEqual(digest, tudo.sha256_file(path))
            self.assertTrue(os.path.isfile(path + ".sha256"))


class Live(unittest.TestCase):
    def serve(self, folder):
        handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=folder)
        handler.log_message = lambda *a, **k: None
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.shutdown)
        self.addCleanup(server.server_close)
        return f"http://127.0.0.1:{server.server_address[1]}/v1"

    def test_detects_a_different_file_in_the_air(self):
        with tempfile.TemporaryDirectory() as base:
            out, root = os.path.join(base, "out"), os.path.join(base, "root")
            write_output(out, {"1": b"abc", "2": b"def"})
            tudo.assemble(out, root)
            url = self.serve(os.path.join(root, "publicacao"))
            self.assertEqual(tudo.verify_live(url, out), [])
            with open(os.path.join(root, "publicacao", "v1", "2.ruas.gz"), "wb") as f:
                f.write(b"adulterado")
            problems = tudo.verify_live(url, out)
            self.assertEqual(len(problems), 1)
            self.assertIn("2.ruas.gz", problems[0])


class Wait(unittest.TestCase):
    def test_retries_until_it_matches(self):
        answers = [["ainda diferente"], ["ainda diferente"], []]
        pauses = []
        result = tudo.wait_for_live("u", "o", tries=5, pause=7, check=lambda *_: answers.pop(0), sleep=pauses.append)
        self.assertEqual(result, [])
        self.assertEqual(pauses, [7, 7])

    def test_gives_up_with_the_last_problems(self):
        pauses = []
        result = tudo.wait_for_live("u", "o", tries=3, pause=1, check=lambda *_: ["x"], sleep=pauses.append)
        self.assertEqual(result, ["x"])
        self.assertEqual(len(pauses), 2)  # não espera depois da última tentativa


if __name__ == "__main__":
    unittest.main()
