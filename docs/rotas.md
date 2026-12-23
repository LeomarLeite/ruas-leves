# Rota pelas vias principais

**Situação:** validada em 23/12/2026, testada num app, no celular, e aprovada. É o **padrão para projetos novos**: use a implementação de referência ([referencia/dart/rotas.dart](../referencia/dart/rotas.dart), com testes) e nunca o caminho mais curto. O passo a passo para um app novo está em [rotas-no-app.md](rotas-no-app.md).

Para quem desenha um caminho sobre estes arquivos. O ruas-leves só entrega os arquivos; a rota é calculada no aparelho, pelo app.

## O problema
Um app que traça o **caminho mais curto** corta por ruas locais e por trechos sem asfalto, mesmo havendo uma via principal ao lado. Num trajeto de 18 km em Palmas (saída sul até o centro), a rota mais curta tinha 16,9 km, com 2,5 km de terra. Com a regra abaixo, a rota tem 18,2 km, 94% em vias principais e secundárias, e cerca de 0,9 km de terra, só na saída da origem.

## A ideia
Dar um peso a cada metro conforme a rua, escolher a menor soma, oferecer alternativas pela mesma regra e calcular tudo no aparelho, sem consultar nenhum serviço e sem servidor.

## A regra
1. **Ir pelas vias principais**, não pelo caminho mais curto.
2. **Evitar rua sem asfalto**, qualquer que seja a classe (há rodovia sem asfalto). Ela só entra quando é o caminho até a origem ou o destino, ou quando o asfalto exigiria uma volta enorme.
3. **Alternativas seguem a mesma regra.** O caminho mais curto não é calculado nem oferecido como opção.

Não há dado de tráfego: a classe da via é a única indicação de "rua mais usada".

## Como calcular
Cada metro tem um peso, e vence a menor soma:

| Rua | Peso |
|---|---|
| principal (classe 1) | 1,0 |
| secundária (classe 2) | 1,2 |
| local (classe 3) | 2,0 |
| sem asfalto (bit 8), de qualquer classe | 10,0 |

- **Grafo:** pontos com a mesma coordenada são o mesmo cruzamento. Na mão única, só no sentido dos pontos.
- **Busca:** A* com a distância em linha reta como estimativa (vale porque nenhum peso é menor que 1).
- **Origem e destino:** o ponto de rua mais próximo, a até 800 m, só em trechos onde dá para ir e voltar (componentes fortes com pelo menos 300 pontos, ou o maior). O pedaço fora das ruas fica por conta do app.
- **Alternativas (3 rotas ao todo por padrão; o app pode pedir mais):** depois de cada rota achada, as ligações dela passam a pesar 1,5 vez mais e a busca se repete (até três buscas por rota pedida). Uma rota nova só é aceita se:
  - repetir no máximo 70% do comprimento de cada rota já aceita;
  - custar no máximo 1,4 vez a primeira (nos pesos acima);
  - tiver no máximo 50 m sem asfalto a mais que a primeira.
- **Ordem:** da menor soma para a maior. Uma alternativa pode ter menos metros que a primeira: ela passa por ruas piores, dentro dos limites acima.

Pode não haver alternativa que atenda: nesse caso a resposta tem uma rota só.

## Tempo estimado
Cada rota traz o tempo: o comprimento de cada trecho pela velocidade dele, mais a demora das conversões nos cruzamentos.

**Trechos:**

| Rua | Velocidade suposta |
|---|---|
| principal | 60 km/h |
| secundária | 45 km/h |
| local | 25 km/h |
| sem asfalto, de qualquer classe | 15 km/h |

São **suposições**, não medições: não há trânsito nem semáforo. O app pode trocar as velocidades e deve mostrar o tempo como aproximado.

**Conversões:** em cada ponto do caminho com **3 ou mais vizinhos** (um cruzamento), soma-se `7,5 / (1 + e^-(13 × ângulo / 180 - 6,5))` segundos, com o ângulo em graus entre o trecho que chega e o que sai (0 = em frente, 180 = meia volta). É a curva do perfil de carro do OSRM, que o site openstreetmap.org usa. Seguir em frente custa cerca de 0,01 s; uma curva de 90 graus, 3,75 s; uma meia volta, cerca de 7,5 s. Pontos com menos de 3 vizinhos (uma simples curva da rua) não somam nada.

Velocidades e conversões **não mudam o caminho nem a ordem das rotas**, só o tempo mostrado; uma alternativa pode aparecer com tempo menor que a primeira. Tudo é calculado no aparelho, sem consultar nenhum serviço.

## Quantas opções aparecem
`max` é o teto: só entram as rotas que cumprem os limites acima, então o número depende do trajeto. Num trajeto de 18 km em Palmas (saída sul até o centro, arquivo de 27/11/2026), pedir 3 deu 3 e pedir 8 ou 15 deu 4, entre 17,1 e 18,8 km e de 23 a 28 min. Folgar os limites (até 85% repetido e 1,8 vez o custo) não trouxe outras. Pedir 8 levou cerca de 0,2 s num computador, contra 0,03 s para 3; no celular é mais.

## O que um app precisa fazer
Guardar a **classe** (bits 1 e 2), a **mão única** (bit 4) e o **sem asfalto** (bit 8) de cada rua, montar a rede uma vez por município, calcular fora da linha da tela e mostrar as rotas para o usuário escolher. O passo a passo, com exemplo e o tratamento dos erros, está em [rotas-no-app.md](rotas-no-app.md), e as recomendações de tela, na mesma página.

## Validação
Validada em 23/12/2026: o recurso foi testado num app, no celular, com várias rotas e tempo estimado, e aprovado. O cálculo pode demorar no celular (no computador, pedir 8 rotas levou cerca de 0,2 s): por isso a rede deve ser montada e consultada fora da linha da tela.

## Medição (Palmas-TO, arquivo de 27/11/2026)
300 trajetos sorteados entre pontos pavimentados da área urbana, com mais de 1,5 km:

| | Caminho mais curto | Esta regra |
|---|---|---|
| Comprimento em vias principais e secundárias | 82,2% | 94,9% |
| Comprimento sem asfalto | 2,6% | 0,0% |
| Trajetos com mais de 50 m sem asfalto | 87 | 6 |
| Alongamento (mediana; 9 em cada 10 até) | — | 2%; 9% |

A regra deu 3 rotas em 288 dos 300 trajetos. O maior alongamento foi de 40%.

## Por que peso, e não tempo
Os motores abertos (OSRM, GraphHopper, Valhalla), usados nas rotas do site openstreetmap.org, procuram o menor **tempo**, com uma velocidade para cada tipo de via e de piso. Um peso é o mesmo cálculo com o inverso da velocidade. Comparação nos mesmos 300 trajetos, com velocidades supostas de 65, 50 e 25 km/h por classe:

| Pesos | Vias 1 e 2 | Trajetos com mais de 50 m sem asfalto |
|---|---|---|
| Esta regra (1 / 1,2 / 2 / 10) | 94,9% | 6 |
| Tempo, sem asfalto a 15 km/h (1 / 1,3 / 2,6 / 4,3) | 95,4% | 17 |
| Tempo, sem asfalto a 30 km/h (1 / 1,3 / 2,6 / 2,2) | 95,5% | 43 |

A regra fica como está: nas vias principais dá quase o mesmo e evita mais a terra. Esses motores também leem marcas que o arquivo não traz e usam o tempo das conversões para escolher o caminho; aqui ele só entra no tempo mostrado. O servidor público de demonstração deles não serve de base para os apps (<https://routing.openstreetmap.de/about.html>).

## O que a regra não resolve
- **Rua de terra sem a marca** de superfície no OpenStreetMap conta como pavimentada; o peso da local reduz o risco, mas não o elimina. A correção é marcar a rua no [OpenStreetMap](https://www.openstreetmap.org), e ela chega na geração seguinte.
- Em Palmas, 82% das vias de carro (88% das locais) não têm a marca de superfície, e quase nenhuma tem outra que indique o estado do piso (extrato de 26/11/2026).
- Obra e interdição: via marcada como em construção já fica fora do arquivo; a sem essa marca, ou fechada há pouco, não há como saber. Via particular (`access=private`) ainda entra como comum.
- Não há restrições de conversão: é uma indicação de caminho, não navegação.
