# Rotas num app novo: passo a passo

Guia para quem vai traçar rotas sobre os arquivos do ruas-leves. A regra e as medições estão em [rotas.md](rotas.md); o código é [referencia/dart/rotas.dart](../referencia/dart/rotas.dart), em Dart puro, sem dependências, com testes (`dart run referencia/dart/rotas_test.dart`). Em outra linguagem, porte a referência e os testes juntos: **o padrão é esta regra, nunca o caminho mais curto**.

Tudo é calculado no aparelho: sem servidor, sem serviço pago, sem chave.

## 1. Baixar o arquivo do município
- Endereço: `/v1/<código IBGE>.ruas.gz` (veja [formato.md](formato.md)).
- **Peça o arquivo mesmo sem a localização do usuário.** Se a tela só pedir as ruas depois que a localização chega, ela fica carregando sem fim quando a permissão é negada.
- Confira o tamanho e o SHA-256 pelo índice do estado antes de guardar; só guarde (cache) o arquivo conferido. Para saber se precisa baixar de novo, compare o SHA-256 que você guardou.

## 2. Ler o arquivo
O formato está em [formato.md](formato.md). De cada rua, guarde:

| Dado | Onde está |
|---|---|
| classe (1 principal, 2 secundária, 3 local) | byte da rua, bits 1 e 2 (`byte & 3`) |
| mão única | bit de valor 4 (`byte & 4`); os pontos já vêm no sentido permitido |
| sem asfalto | bit de valor 8 (`byte & 8`) |
| pontos | latitude e longitude |

```dart
final streets = [
  for (final s in lerArquivo(bytes)) // a sua leitura do formato: byte de flags e pontos
    Street(
      s.flags & 3,
      [for (final p in s.points) (lat: p.lat, lng: p.lng)],
      oneWay: s.flags & 4 != 0,
      unpaved: s.flags & 8 != 0,
    ),
];
```

Cuidado: um arquivo cortado ou corrompido pode lançar `Error` (por exemplo, índice fora do intervalo), não só `Exception`. Capture os dois (`on Object`) e trate como arquivo inválido.

## 3. Montar a rede uma vez e calcular fora da linha da tela
Montar a rede de uma cidade grande e procurar rotas leva de décimos de segundo a segundos no celular. Se isso rodar na linha da tela, o app trava.

- **Monte a rede uma vez por município** e reaproveite para todas as consultas.
- **Monte e consulte fora da linha da tela.** Exemplo com um isolate próprio, que guarda a rede e responde às consultas:

```dart
import 'dart:isolate';

import 'rotas.dart';

class RouteWorker {
  RouteWorker._(this._commands);

  final SendPort _commands;

  /// Monta a rede uma vez, no isolate; a tela continua livre.
  static Future<RouteWorker> start(List<Street> streets) async {
    final ready = ReceivePort();
    await Isolate.spawn(_run, (ready.sendPort, streets));
    return RouteWorker._(await ready.first as SendPort);
  }

  static void _run((SendPort, List<Street>) start) {
    final network = StreetNetwork(start.$2);
    final inbox = ReceivePort();
    start.$1.send(inbox.sendPort);
    inbox.listen((message) {
      final (from, to, reply) = message as (Point, Point, SendPort);
      reply.send(network.routes(from, to));
    });
  }

  Future<List<StreetRoute>> routes(Point from, Point to) async {
    final reply = ReceivePort();
    _commands.send((from, to, reply.sendPort));
    return (await reply.first as List).cast<StreetRoute>();
  }
}
```

Uso: `final worker = await RouteWorker.start(streets);` ao abrir o município, e `await worker.routes(origem, destino)` a cada pedido. Mostre um indicador de progresso enquanto espera.

- **Sempre use a posição atual** do usuário ao pedir um caminho; não reaproveite uma posição guardada de antes.

## 4. O que a rota devolve
`routes(origem, destino)` devolve até 3 rotas (`max` muda o teto), **a recomendada primeiro**. Cada uma traz:

| Campo | Uso |
|---|---|
| `points` | a linha a desenhar no mapa |
| `meters` | comprimento real |
| `unpavedMeters` | metros sem asfalto, para o aviso |
| `mainMeters` | metros em via principal ou secundária |
| `time` | tempo estimado (trechos e conversões), sem trânsito |

A rota começa e termina no ponto de rua mais próximo (até 800 m). O pedaço entre a posição do usuário e a rua fica por conta do app.

## 5. Tratar os erros
| Situação | O que fazer |
|---|---|
| O arquivo não baixa | Mensagem clara e botão "tentar de novo". Se houver uma cópia conferida em cache, use-a. |
| O arquivo vem cortado ou não confere (tamanho, SHA-256, leitura) | Descarte, não guarde e baixe de novo. Capture `Error` e `Exception`. Nunca monte a rede com um arquivo que não conferiu. |
| Sem permissão de localização | O mapa e as ruas continuam funcionando. Explique por que a localização ajuda e ofereça pedir de novo ou escolher a origem à mão. |
| O usuário está fora do município | Se a origem cai bem fora da região das ruas do arquivo, diga que o município carregado é outro e ofereça carregar o do lugar onde ele está. |
| Sem rua a até 800 m, ou sem caminho entre os dois pontos | `routes` devolve uma lista vazia nos dois casos. Diga que não foi possível traçar um caminho de carro e ofereça abrir o destino no app de mapas. Para separar os dois casos, meça você mesmo a distância da origem e do destino até o ponto de rua mais próximo. |
| O destino é o próprio ponto de partida | Vem uma rota de 0 m: mostre "você já está lá" em vez de um cartão. |

## 6. Recomendações de tela
Foram as que o teste no celular aprovou.

- **Até 3 rotas, a recomendada primeiro.** A primeira da lista é a recomendada e vem marcada.
- **Troca tocando no cartão ou na linha do mapa.** A rota escolhida fica em destaque e as outras esmaecidas. O cartão é um botão (acessibilidade: indique qual está selecionado).
- **Tempo como "cerca de".** É estimativa, sem trânsito: "cerca de 23 min", arredondado para cima em minutos.
- **Diga a diferença de distância** em relação à recomendada, só quando vale a pena (cerca de 300 m ou mais): "1,2 km mais longa", "800 m mais curta"; abaixo disso, "parecida".
- **Avise os metros sem asfalto** de cada rota, a partir de uns 50 m: "cerca de 400 m sem asfalto". Se todas as rotas têm quase o mesmo trecho de terra (por exemplo, a saída da origem), diga uma vez acima dos cartões, para não repetir.
- **Botão para abrir no app de mapas** do aparelho (esquema de endereço do sistema, como `geo:` no Android), sempre à vista, mesmo com a lista rolando. Ao lado, avise que outro app pode escolher outro caminho.
- **Crédito ao OpenStreetMap** visível no mapa: © OpenStreetMap contributors. Os arquivos seguem a licença ODbL (veja [DADOS.md](../DADOS.md)).
- Mostre o que a rota **não** é: uma indicação de caminho, não navegação curva a curva.

## Lista para conferir antes de publicar o app
- [ ] O arquivo é pedido mesmo sem localização.
- [ ] A rede é montada uma vez e as consultas rodam fora da linha da tela.
- [ ] Arquivo que não baixa ou vem cortado tem mensagem e não é guardado.
- [ ] Sem permissão, fora do município, sem rua perto e sem caminho têm mensagem própria.
- [ ] No máximo 3 rotas, a recomendada primeiro, troca por cartão e por linha.
- [ ] Tempo como "cerca de", diferença de distância e aviso de sem asfalto.
- [ ] Botão do app de mapas e crédito ao OpenStreetMap.
- [ ] Nenhum cálculo de "caminho mais curto" no app.
