# Recursos do ruas-leves

Um arquivo pequeno de ruas por município do Brasil, gerado a partir do OpenStreetMap, para desenhar um mapa simples e traçar rotas no celular **sem depender de um serviço de mapas** e sem internet depois de baixado.

## O que há em cada arquivo
Cada município tem um arquivo `<código IBGE>.ruas.gz` com **só as ruas de carro e os nomes**: sem prédios, comércios, parques ou rios. De cada rua, o arquivo traz:

| Dado | Para que serve |
|---|---|
| **Classe** (principal, secundária ou local) | desenhar com espessuras diferentes e preferir as vias principais nas rotas |
| **Nome** | mostrar o nome da rua |
| **Mão única** | respeitar o sentido ao traçar rotas (os pontos já vêm no sentido permitido) |
| **Sem asfalto** | evitar a rua de terra e avisar quantos metros dela a rota tem |
| **Cruzamentos** | ruas que se encontram têm um ponto com a mesma coordenada, o que permite calcular caminhos pelas ruas |
| **Pontos** | a linha da rua, com precisão de cerca de 1 m (simplificada com folga de 5 m) |

O formato completo está em [formato.md](formato.md).

## Números da geração de dezembro de 2026
| Medida | Valor |
|---|---|
| Municípios com arquivo | 5.570 dos 5.571 (Afuá, no Pará, ficou sem arquivo) |
| Total | cerca de 120 MB |
| Mediana por município | cerca de 13 KB |
| Maior (São Paulo) | cerca de 1,6 MB |

## Como saber se os arquivos são os seus
- Um **índice geral** pequeno, assinado com Ed25519, traz o SHA-256 de cada índice de estado; o índice de cada estado traz o SHA-256 de cada município. **Uma assinatura cobre tudo.**
- O app confere a assinatura, o índice do estado e o arquivo do município antes de usar.
- Para saber se precisa baixar de novo, compara o SHA-256 que guardou. Quem muda é só o que mudou.
- Ferramenta de conferência: `node ferramentas/assinar.mjs conferir <pasta> <chave pública>`.

## Rotas (novo em dezembro de 2026)
Um app que traça o **caminho mais curto** corta por rua local e por trecho sem asfalto, mesmo havendo uma via principal ao lado. O ruas-leves traz uma forma melhor de traçar rotas, validada num app, no celular, e adotada como **padrão para projetos novos**.

### O que muda para quem usa o app
- **Rota pelas vias principais.** A rota prefere avenidas e rodovias e evita rua de terra (que só entra se for o único caminho até a origem ou o destino).
- **Até 3 opções**, a recomendada primeiro. O usuário troca tocando no cartão ou na linha do mapa.
- **Tempo estimado** de cada rota, em "cerca de X min". Conta a velocidade de cada tipo de rua e a **demora das curvas nos cruzamentos** (seguir em frente quase não demora; uma curva de 90 graus soma 3,75 s; uma meia volta, cerca de 7,5 s).
- **Aviso de rua sem asfalto**, com os metros, e a diferença de distância entre as opções.
- **Botão para abrir no app de mapas** do aparelho, para quem quiser navegar curva a curva.
- **Tudo no aparelho:** sem servidor, sem serviço pago, sem chave e sem internet depois de baixado o arquivo do município.

### Quanto melhora (medido em Palmas, 300 trajetos sorteados)
| | Caminho mais curto | Rota pelas vias principais |
|---|---|---|
| Comprimento em vias principais e secundárias | 82,2% | 94,9% |
| Comprimento sem asfalto | 2,6% | 0,0% |
| Trajetos com mais de 50 m sem asfalto | 87 de 300 | 6 de 300 |
| Alongamento (mediana; 9 em cada 10 até) | — | 2%; 9% |

Num trajeto de 18 km, a rota mais curta tinha 16,9 km e 2,5 km de terra; a nova tem 18,2 km, 94% em vias principais e secundárias, e cerca de 0,9 km de terra, só na saída da origem.

### Para quem desenvolve
- **Referência pronta, com testes:** [referencia/dart/rotas.dart](../referencia/dart/rotas.dart) (Dart puro, sem dependências).
- **Passo a passo para um app novo,** com o cálculo fora da linha da tela, o tratamento de erros e as recomendações de tela: [rotas-no-app.md](rotas-no-app.md).
- **A regra e as medições:** [rotas.md](rotas.md).
- Em outra linguagem, porte a referência e os testes juntos. **Projetos novos usam a referência e nunca o caminho mais curto.**

## Ferramentas (linha de comando)
| Ferramenta | O que faz |
|---|---|
| `ferramentas/atualizar.py` | baixa as cinco regiões, confere, gera tudo e mostra o que mudou |
| `ferramentas/gerar.py` | gera os arquivos a partir dos extratos já baixados |
| `ferramentas/assinar.mjs` | gera as chaves, assina o índice e confere a pasta inteira |
| `ferramentas/ler.py` | leitor de referência do formato, sem dependências |
| `ferramentas/tabela_ibge.py` | refaz a tabela de municípios a partir do IBGE |

A **tabela de municípios** (código, nome, estado e sede) já vem pronta em [tabela/municipios.json](../tabela/municipios.json). Fonte: IBGE, Localidades do Brasil (2022).

## Histórico dos recursos
| Quando | Recurso |
|---|---|
| Novembro de 2026 | gerador por município, índice assinado, leitor de referência |
| Novembro de 2026 | cruzamentos entre as ruas e marca de mão única |
| Novembro de 2026 | marca de rua sem asfalto |
| Dezembro de 2026 | rota pelas vias principais, com várias opções, tempo estimado e tempo das curvas |
| Dezembro de 2026 | guia de uso das rotas em um app novo |
| Dezembro de 2026 | tabela de municípios do IBGE no repositório |

## Licenças e créditos
- **Dados de ruas:** © OpenStreetMap contributors, [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/). Dê o crédito onde o mapa aparecer.
- **Código:** Mozilla Public License 2.0.
- **Tabela de municípios:** Fonte: IBGE, Localidades do Brasil (2022).
- **Crédito do projeto:** ruas-leves, de Leomar Leite.
- Detalhes em [DADOS.md](../DADOS.md).
