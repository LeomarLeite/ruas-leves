# Atualizar e publicar os mapas (sem depender de nenhuma IA)

Este guia refaz **todo o caminho** que leva os mapas do OpenStreetMap até o seu endereço e à aba Releases, com um só programa: `ferramentas/atualizar_tudo.py`. Dá para rodar todo mês, ou quando quiser dados novos.

## O que o programa faz
| Passo | O que acontece |
|---|---|
| Antes de tudo | confere o ambiente (Python, Node, chaves, configuração). Falha logo, antes de gastar uma hora de geração |
| 1. Baixar e gerar | baixa as cinco regiões (cerca de 2 GB), confere o MD5 de cada uma e gera os arquivos de todos os municípios (cerca de 45 minutos) |
| 2. Conferir | mostra o que mudou desde a geração anterior e **para e pergunta** antes de seguir |
| 3. Assinar | assina o índice com a sua chave e confere a assinatura e todos os arquivos |
| 4. Pacote | monta o `.zip` da aba Releases e o SHA-256 dele |
| 5. Montar a publicação | coloca os arquivos em `publicacao/v1/` e guarda a versão que estava no ar em `anterior-v1/` |
| 6. Publicar e conferir | pergunta, publica na Cloudflare e confere que o que está no ar é o que foi gerado |

O programa **sempre pergunta** antes de assinar e antes de publicar. Nada vai ao ar sem você digitar `sim`.

## Preparar (uma vez só)
1. **Python 3.10 ou mais novo** e o ambiente do projeto:
   ```powershell
   python -m venv .venv
   .venv\Scripts\Activate.ps1
   pip install -r requirements.txt
   ```
2. **Node 20 ou mais novo** (assina e publica).
3. **Chaves de assinatura:** `node ferramentas/assinar.mjs gerar-chaves`. Guarde a **privada** num cofre de senhas (ela nunca vai ao repositório nem a uma conversa). A **pública** não é segredo: os apps a usam para conferir a assinatura.
4. **Pasta de publicação** (fora do repositório), com esta forma:
   ```text
   <pasta de publicação>/
     publicar/wrangler.jsonc    sua configuração, com o seu domínio
   ```
   Copie `publicar/wrangler.exemplo.jsonc` do repositório para `<pasta de publicação>/publicar/wrangler.jsonc` e troque `seu-dominio.exemplo` pelo seu domínio. As outras pastas (`publicacao/`, `anterior-v1/`, `pacotes/`) o programa cria.
5. **Entrar na Cloudflare** (uma vez): `npx wrangler login`. Se a publicação já funciona no seu computador, isso já está feito.
6. **Tabela de municípios:** já vem em `tabela/municipios.json`.

## Todo mês
Numa janela do PowerShell, na pasta do projeto, com o ambiente ativo. Feche programas pesados antes (o pico de memória é de cerca de 5 GB) e deixe o computador ligado e sem suspender.

```powershell
$env:RUAS_CHAVE = "<cole aqui a chave privada>"
$env:RUAS_CHAVE_PUBLICA = "<cole aqui a chave pública>"
python ferramentas/atualizar_tudo.py --extratos <pasta>\extratos --saida <pasta>\saida --publicacao <pasta de publicação>
```

- As variáveis valem só nessa janela; feche-a no fim. Não escreva a chave em arquivo do projeto.
- Se a pasta `saida` já tem a geração anterior, o programa compara com ela, guarda uma cópia em `saida.anterior` e preserva a data dos municípios que não mudaram.
- O programa para no resumo (passo 2). Leia antes de digitar `sim`.

## O que conferir no resumo
- **Municípios com arquivo:** deve ser igual ou maior que antes (hoje 5.570 dos 5.571; Afuá, no Pará, fica sem arquivo).
- **ATENÇÃO — perdeu ruas:** uma cidade com menos de 80% das ruas de antes. Pode ser um limite que mudou no OpenStreetMap ou um extrato incompleto. Na dúvida, **não continue**: digite `não` e investigue.
- **Municípios a menos:** idem. Nunca troque arquivos bons por piores.

## Ensaio, sem risco
```powershell
python ferramentas/atualizar_tudo.py --saida <pasta>\saida --publicacao <pasta de publicação> --sem-gerar --ensaio
```
Usa a geração que já existe, monta tudo e roda o `wrangler` com `--dry-run`: **nada vai ao ar**.

## Outras opções
| Opção | Para que serve |
|---|---|
| `--sem-gerar` | pula o download e a geração e usa a pasta de saída como está (por exemplo, para retomar depois de uma falha na publicação) |
| `--sem-publicar` | para depois de assinar e montar o pacote; publica depois, com `--sem-gerar` |
| `--ensaio` | publica só de mentira (`wrangler --dry-run`) |
| `--voltar` | volta a versão anterior (`anterior-v1/`) e publica de novo |
| `--tabela <arquivo>` | usa outra tabela de municípios |

## Se algo der errado
- **O programa diz o que falta antes de começar** (chave, Node, configuração): resolva e rode de novo.
- **O download não conferiu (MD5):** rode de novo; ele recomeça o arquivo.
- **Quebrou depois da geração:** rode com `--sem-gerar`, sem refazer os 45 minutos.
- **A conferência do que está no ar não bate:** logo depois de publicar, a Cloudflare ainda está espalhando os arquivos, então o programa tenta de novo a cada 20 segundos, por até 4 minutos. Só se continuar diferente ele avisa quais arquivos diferem; aí rode `--voltar` para repor a versão anterior e investigue.
- **O índice antigo continua aparecendo:** o índice fica até 1 hora em cache para quem já o abriu. O programa confere sem o cache.
- **A memória acabou:** feche os outros programas e rode de novo com `--sem-gerar` só se a geração já tinha terminado; senão, refaça a geração.

## Anexar o pacote à aba Releases
O programa monta, em `<pasta de publicação>/pacotes/`, o arquivo `ruas-leves-brasil-AAAAMMDD.zip` e o `.sha256` dele.

1. No GitHub, abra o repositório → **Releases** → **Draft a new release**.
2. **Choose a tag:** crie uma nova (por exemplo `2026.12`). Nunca mova nem apague uma tag que já foi publicada.
3. **Título:** `Ruas do Brasil — dezembro de 2026` (troque o mês).
4. **Descrição:** use o modelo abaixo.
5. Arraste para a Release o `.zip` e o `.sha256`.
6. Clique em **Publish release**.

Modelo da descrição:

```text
Ruas de carro de 5.570 dos 5.571 municípios do Brasil (Afuá, PA, fica sem arquivo), geradas do OpenStreetMap em <mês e ano>.

Cada arquivo traz as ruas de carro, os nomes, a mão única, a marca de rua sem asfalto e os cruzamentos.
Formato e endereços: docs/formato.md. Recursos e novidades: docs/recursos.md.
Rotas pelas vias principais (referência, guia e testes): docs/rotas.md e docs/rotas-no-app.md.

SHA-256 do pacote: <conteúdo do arquivo .sha256>

Dados © OpenStreetMap contributors, ODbL 1.0. Código MPL 2.0. Crédito: ruas-leves, de Leomar Leite.
Tabela de municípios: Fonte: IBGE, Localidades do Brasil (2022).
```

## Cuidados
- **A chave privada** fica só no seu cofre de senhas e na variável da janela. Se vazar, gere outro par, assine de novo e troque a chave pública nos apps.
- **Publicar na nuvem** mexe no seu domínio: confira o domínio que o programa mostra antes de digitar `sim`.
- **Docker e outros projetos pesados** desligados durante a geração.
- **Atualizar o repositório:** depois de uma geração nova, atualize a tabela de medidas do README (arquivos, total, mediana e maior) numa branch e abra um pull request.
