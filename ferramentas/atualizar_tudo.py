# Copyright (c) 2026 Leomar Leite (ruas-leves).
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at
# https://mozilla.org/MPL/2.0/.
"""Atualização de ponta a ponta, sem depender de nenhuma IA: baixa, gera, confere, assina, monta
a pasta de publicação e o pacote da aba Releases, publica e confere o que ficou no ar.

    python ferramentas/atualizar_tudo.py --extratos <pasta> --saida <pasta> --publicacao <pasta>

Opções:
    --tabela <arquivo>   tabela de municípios (padrão: tabela/municipios.json)
    --sem-gerar          pula o download e a geração (usa a pasta de saída como está)
    --sem-publicar       para depois de assinar e montar a pasta e o pacote
    --ensaio             publica só de mentira (wrangler --dry-run) e não confere o ar
    --voltar             volta a publicação anterior (guardada em anterior-v1) e publica

Variáveis de ambiente (nunca no repositório):
    RUAS_CHAVE           chave privada de assinatura (node ferramentas/assinar.mjs gerar-chaves)
    RUAS_CHAVE_PUBLICA   a chave pública correspondente, para conferir a assinatura

A pasta de publicação tem esta forma (veja publicar/README.md):
    publicacao/          o que a Cloudflare serve (v1/ e _headers); montada por este programa
    publicar/wrangler.jsonc   a sua configuração, com o seu domínio; fica fora do Git
    anterior-v1/         cópia da publicação anterior, para voltar
    pacotes/             o .zip para a aba Releases e o SHA-256 dele

Passo a passo e solução de problemas: docs/atualizacao.md.
"""

import argparse
import hashlib
import importlib.util
import io
import json
import os
import random
import re
import shutil
import subprocess
import sys
import time
import urllib.request
import zipfile
from datetime import datetime, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
LOST_RATIO = 0.8  # uma cidade com menos de 80% das ruas de antes merece atenção
SAMPLE = 30  # cidades conferidas no ar
TRIES = 12  # a Cloudflare leva um tempo para espalhar os arquivos novos: até 12 x 20 s
PAUSE = 20
AGENT = {"User-Agent": "ruas-leves"}


def say(text: str) -> None:
    print(f"\n[{time.strftime('%H:%M:%S')}] {text}", flush=True)


def load_index(folder: str) -> dict:
    """O que a pasta de saída tem: código (texto) -> dados do município."""
    found = {}
    states = os.path.join(folder, "estados")
    if os.path.isdir(states):
        for name in sorted(os.listdir(states)):
            with io.open(os.path.join(states, name), encoding="utf-8") as f:
                found.update(json.load(f)["cities"])
    return found


def compare(before: dict, after: dict) -> dict:
    """Diferenças entre duas gerações: novos, retirados, alterados e os que perderam muitas ruas."""
    new = sorted(k for k in after if k not in before)
    removed = sorted(k for k in before if k not in after)
    changed = sorted(k for k in after if k in before and before[k]["sha256"] != after[k]["sha256"])
    lost = sorted(k for k in changed if after[k]["streets"] < before[k]["streets"] * LOST_RATIO)
    return {"new": new, "removed": removed, "changed": changed, "lost": lost}


def read_domain(config: str) -> str:
    """O domínio do wrangler.jsonc (JSON com comentários de linha)."""
    with io.open(config, encoding="utf-8") as f:
        text = re.sub(r"^\s*//.*$", "", f.read(), flags=re.MULTILINE)
    return json.loads(text)["routes"][0]["pattern"]


def sha256_file(path: str) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def run(command, **options) -> None:
    print("  $ " + " ".join(str(c) for c in command), flush=True)
    subprocess.run(command, check=True, **options)


def ask(question: str) -> bool:
    return input(f"{question} (digite sim para continuar) ").strip().lower() == "sim"


def check_environment(args) -> list:
    """Tudo o que pode falhar no meio do caminho, conferido antes de gastar uma hora de geração."""
    problems = []
    if not args.voltar and not args.sem_gerar:
        if importlib.util.find_spec("osmium") is None:
            problems.append("falta o pyosmium: ative o ambiente (pip install -r requirements.txt)")
        if not os.path.isfile(args.tabela):
            problems.append(f"tabela de municípios não encontrada: {args.tabela}")
    if not shutil.which("node"):
        problems.append("falta o Node (usado para assinar)")
    if not args.voltar:
        if not os.environ.get("RUAS_CHAVE", "").strip():
            problems.append("defina RUAS_CHAVE com a chave privada de assinatura")
        if not os.environ.get("RUAS_CHAVE_PUBLICA", "").strip():
            problems.append("defina RUAS_CHAVE_PUBLICA com a chave pública (para conferir a assinatura)")
    if args.publicacao is None:
        if not args.sem_publicar:
            problems.append("informe --publicacao <pasta> (ou use --sem-publicar)")
    elif not args.sem_publicar or args.voltar:
        if not shutil.which("npx"):
            problems.append("falta o npx (vem com o Node), usado para publicar")
        if not os.path.isfile(config_path(args.publicacao)):
            problems.append(f"falta {config_path(args.publicacao)} (copie publicar/wrangler.exemplo.jsonc)")
    return problems


def config_path(root: str) -> str:
    return os.path.join(root, "publicar", "wrangler.jsonc")


def backup_output(out: str) -> None:
    """Guarda a geração anterior ao lado da pasta de saída, para o caso de a nova dar errado."""
    if os.path.isfile(os.path.join(out, "indice.json")):
        old = out.rstrip("\\/") + ".anterior"
        if os.path.exists(old):
            shutil.rmtree(old)
        shutil.copytree(out, old)
        print(f"  geração anterior guardada em {old}")


def sign(out: str) -> None:
    script = os.path.join(HERE, "assinar.mjs")
    run(["node", script, "assinar", out])
    run(["node", script, "conferir", out, os.environ["RUAS_CHAVE_PUBLICA"].strip()])


def same_index(a: str, b: str) -> bool:
    try:
        return sha256_file(os.path.join(a, "indice.json")) == sha256_file(os.path.join(b, "indice.json"))
    except OSError:
        return False


def assemble(out: str, root: str) -> str:
    """Põe a saída em publicacao/v1 e guarda a publicação anterior em anterior-v1."""
    site = os.path.join(root, "publicacao")
    v1 = os.path.join(site, "v1")
    back = os.path.join(root, "anterior-v1")
    os.makedirs(site, exist_ok=True)
    if os.path.isdir(v1):
        # Se a pasta já tem esta mesma versão (rodou de novo, ou foi um ensaio), a cópia para
        # voltar continua sendo a versão anterior de verdade.
        if not same_index(v1, out):
            if os.path.exists(back):
                shutil.rmtree(back)
            shutil.copytree(v1, back)
        shutil.rmtree(v1)
    shutil.copytree(out, v1)
    shutil.copyfile(os.path.join(REPO, "publicar", "_headers"), os.path.join(site, "_headers"))
    return v1


def rollback(root: str) -> None:
    back = os.path.join(root, "anterior-v1")
    if not os.path.isdir(back):
        raise SystemExit("não há anterior-v1 para voltar")
    v1 = os.path.join(root, "publicacao", "v1")
    if os.path.isdir(v1):
        shutil.rmtree(v1)
    shutil.copytree(back, v1)


def make_package(out: str, root: str) -> tuple:
    """O .zip da aba Releases (os arquivos na raiz do zip) e o SHA-256 dele."""
    folder = os.path.join(root, "pacotes")
    os.makedirs(folder, exist_ok=True)
    path = os.path.join(folder, f"ruas-leves-brasil-{datetime.now(timezone.utc):%Y%m%d}.zip")
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as pack:
        for base, _, names in os.walk(out):
            for name in sorted(names):
                full = os.path.join(base, name)
                pack.write(full, os.path.relpath(full, out).replace(os.sep, "/"))
    digest = sha256_file(path)
    with io.open(path + ".sha256", "w", encoding="utf-8", newline="\n") as f:
        f.write(f"{digest}  {os.path.basename(path)}\n")
    return path, digest


def fetch(url: str) -> bytes:
    with urllib.request.urlopen(urllib.request.Request(url, headers=AGENT), timeout=60) as r:
        return r.read()


def verify_live(base_url: str, out: str, sample: int = SAMPLE) -> list:
    """Compara o que está no ar com a pasta de saída. O ?conferir=... passa por cima do cache."""
    problems = []
    stamp = f"?conferir={int(time.time())}"
    for name in ("indice.json", "indice.json.sig"):
        with open(os.path.join(out, name), "rb") as f:
            local = f.read()
        try:
            if fetch(f"{base_url}/{name}{stamp}") != local:
                problems.append(f"{name} no ar é diferente do local")
        except OSError as error:
            problems.append(f"{name}: não abriu ({error})")
    index = load_index(out)
    for code in random.sample(sorted(index), min(sample, len(index))):
        try:
            data = fetch(f"{base_url}/{code}.ruas.gz{stamp}")
        except OSError as error:
            problems.append(f"{code}.ruas.gz: não abriu ({error})")
            continue
        if hashlib.sha256(data).hexdigest() != index[code]["sha256"]:
            problems.append(f"{code}.ruas.gz no ar é diferente do índice")
    return problems


def wait_for_live(base_url: str, out: str, tries: int = TRIES, pause: float = PAUSE, check=None, sleep=time.sleep) -> list:
    """Confere o que está no ar, tentando de novo enquanto a publicação ainda se espalha."""
    check = check or verify_live
    problems = []
    for attempt in range(1, tries + 1):
        problems = check(base_url, out)
        if not problems:
            return []
        if attempt < tries:
            print(f"  ainda não confere (tentativa {attempt} de {tries}); nova tentativa em {pause:.0f} s", flush=True)
            sleep(pause)
    return problems


def deploy(root: str, dry: bool) -> None:
    command = [shutil.which("npx"), "wrangler", "deploy", "--config", os.path.join("publicar", "wrangler.jsonc")]
    if dry:
        command.append("--dry-run")
    run(command, cwd=root)


def summary(before: dict, after: dict, diff: dict) -> bool:
    """Mostra o que mudou; devolve verdadeiro se há algo que pede atenção."""
    total = sum(v["bytes"] for v in after.values())
    print(f"  municípios com arquivo: {len(after)} (antes: {len(before)})")
    print(f"  total: {total / 1e6:.1f} MB")
    print(f"  novos: {len(diff['new'])}; alterados: {len(diff['changed'])}; retirados: {len(diff['removed'])}")
    attention = False
    if len(after) < len(before):
        attention = True
        print(f"  ATENÇÃO: {len(before) - len(after)} municípios a menos que na geração anterior")
    for code in diff["lost"][:20]:
        attention = True
        print(f"  ATENÇÃO: município {code} perdeu ruas: {before[code]['streets']} -> {after[code]['streets']}")
    if len(diff["lost"]) > 20:
        print(f"  ... e mais {len(diff['lost']) - 20}")
    return attention


def parse(argv):
    p = argparse.ArgumentParser(description="Atualização de ponta a ponta do ruas-leves (veja docs/atualizacao.md).")
    p.add_argument("--extratos", help="pasta dos extratos baixados")
    p.add_argument("--saida", help="pasta da geração (pode já ter a anterior)")
    p.add_argument("--publicacao", help="pasta de publicação (publicacao/, publicar/, anterior-v1/, pacotes/)")
    p.add_argument("--tabela", default=os.path.join(REPO, "tabela", "municipios.json"))
    p.add_argument("--sem-gerar", action="store_true")
    p.add_argument("--sem-publicar", action="store_true")
    p.add_argument("--ensaio", action="store_true")
    p.add_argument("--voltar", action="store_true")
    args = p.parse_args(argv)
    if not args.voltar and not args.saida:
        p.error("informe --saida")
    if not args.voltar and not args.sem_gerar and not args.extratos:
        p.error("informe --extratos (ou use --sem-gerar)")
    return args


def main(argv=None) -> int:
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="replace")  # acentos certos no terminal do Windows
    args = parse(argv)
    problems = check_environment(args)
    if problems:
        print("Antes de começar, resolva:")
        for problem in problems:
            print(f"  - {problem}")
        return 1

    if args.voltar:
        say("Voltando a publicação anterior")
        rollback(args.publicacao)
        if not ask(f"Publicar de volta a versão anterior de {read_domain(config_path(args.publicacao))}?"):
            print("Nada foi publicado. A pasta publicacao/v1 já está com a versão anterior.")
            return 1
        deploy(args.publicacao, dry=args.ensaio)
        print("Pronto. A versão anterior está no ar.")
        return 0

    before = load_index(args.saida)
    if not args.sem_gerar:
        say("1/6 Baixando e gerando (cerca de 45 minutos; pico de memória de uns 5 GB)")
        backup_output(args.saida)
        run([sys.executable, "-u", os.path.join(HERE, "atualizar.py"), args.tabela, args.extratos, args.saida])
    after = load_index(args.saida)
    if not after:
        print("A pasta de saída não tem arquivos. Nada a publicar.")
        return 1

    say("2/6 Conferindo o que mudou")
    attention = summary(before, after, compare(before, after))
    question = "Conferiu o resumo acima e quer continuar e assinar?"
    if attention:
        question = "HÁ ATENÇÕES no resumo (acima). Mesmo assim, continuar e assinar?"
    if not ask(question):
        print("Parado. Nada foi assinado nem publicado.")
        return 1

    say("3/6 Assinando e conferindo a assinatura")
    sign(args.saida)

    say("4/6 Montando o pacote da aba Releases")
    path, digest = make_package(args.saida, args.publicacao or os.path.dirname(os.path.abspath(args.saida)))
    print(f"  {path}\n  SHA-256: {digest}")

    if args.sem_publicar:
        print("\nParado antes de publicar (--sem-publicar). Assinatura e pacote prontos.")
        return 0

    say("5/6 Montando a pasta de publicação")
    assemble(args.saida, args.publicacao)
    domain = read_domain(config_path(args.publicacao))
    print(f"  pronta; a publicação anterior ficou em {os.path.join(args.publicacao, 'anterior-v1')}")
    question = f"Publicar agora em {domain}?"
    if args.ensaio:
        question = f"Ensaio: rodar o wrangler com --dry-run para {domain} (nada vai ao ar)?"
    if not ask(question):
        print("Parado antes de publicar. A pasta está montada; rode de novo com --sem-gerar para publicar.")
        return 1
    deploy(args.publicacao, dry=args.ensaio)

    if args.ensaio:
        print("\nEnsaio terminado: nada foi para o ar.")
        return 0
    say("6/6 Conferindo o que está no ar")
    errors = wait_for_live(f"https://{domain}/v1", args.saida)
    if errors:
        print(f"O QUE ESTÁ NO AR NÃO CONFERE, mesmo depois de {TRIES * PAUSE / 60:.0f} minutos de espera:")
        for error in errors:
            print(f"  - {error}")
        print("Rode de novo a conferência com --sem-gerar ou volte com --voltar.")
        return 1
    print(f"Conferido: o índice, a assinatura e {SAMPLE} municípios sorteados no ar são os de agora.")
    print("O índice pode ficar até 1 hora em cache para quem já o abriu.")
    print("Falta só anexar o pacote da pasta pacotes/ a uma nova Release (docs/atualizacao.md).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
