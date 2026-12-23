// Copyright (c) 2026 Leomar Leite (ruas-leves).
// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at
// https://mozilla.org/MPL/2.0/.

/// Implementação de referência da regra de rota do ruas-leves (docs/rotas.md): vias principais,
/// sem asfalto só quando não há outro jeito, e alternativas que seguem a mesma regra. O caminho
/// mais curto não é calculado nem oferecido. Dart puro, sem dependências.
library;

import 'dart:math' as math;
import 'dart:typed_data';

typedef Point = ({double lat, double lng});

/// Uma rua como o arquivo FRU1 entrega.
class Street {
  const Street(
    this.kind,
    this.points, {
    this.oneWay = false,
    this.unpaved = false,
  });

  /// 1 principal, 2 secundária, 3 local.
  final int kind;

  /// Na mão única, no sentido permitido aos veículos.
  final List<Point> points;
  final bool oneWay;
  final bool unpaved;
}

/// Quanto cada metro pesa na escolha do caminho. Nenhum peso pode ser menor que 1.
class Weights {
  const Weights({
    this.main = 1.0,
    this.secondary = 1.2,
    this.local = 2.0,
    this.unpaved = 10.0,
  });

  final double main;
  final double secondary;
  final double local;

  /// Vale no lugar do peso da classe.
  final double unpaved;

  double of(int kind, {required bool isUnpaved}) => isUnpaved
      ? unpaved
      : switch (kind) {
          1 => main,
          2 => secondary,
          _ => local,
        };
}

/// Velocidades supostas, em km/h, só para estimar o tempo: não há trânsito nem semáforo (as
/// conversões entram à parte, veja [turnSeconds]). Não mudam o caminho escolhido (isso é com os
/// [Weights]).
class Speeds {
  const Speeds({
    this.main = 60,
    this.secondary = 45,
    this.local = 25,
    this.unpaved = 15,
  });

  final double main;
  final double secondary;
  final double local;

  /// Vale no lugar da velocidade da classe.
  final double unpaved;

  double of(int kind, {required bool isUnpaved}) => isUnpaved
      ? unpaved
      : switch (kind) {
          1 => main,
          2 => secondary,
          _ => local,
        };
}

/// Um caminho pelas ruas.
class StreetRoute {
  const StreetRoute({
    required this.points,
    required this.meters,
    required this.unpavedMeters,
    required this.mainMeters,
    required this.cost,
    required this.time,
  });

  final List<Point> points;

  /// Comprimento real.
  final double meters;

  /// Quanto do comprimento é sem asfalto (para o app avisar).
  final double unpavedMeters;

  /// Quanto é por via principal ou secundária.
  final double mainMeters;

  /// Comprimento com os pesos: é o que ordena as rotas.
  final double cost;

  /// Tempo estimado: o trecho de cada rua pela [Speeds] dela, mais a demora das conversões nos
  /// cruzamentos ([turnSeconds]). Só informa: não entra no [cost], então não muda a escolha nem
  /// a ordem das rotas.
  final Duration time;
}

/// Alternativa: no máximo esta fração do comprimento repetida de uma rota já aceita.
const maxShared = 0.7;

/// Alternativa: custo de no máximo tantas vezes o da primeira rota.
const maxCostRatio = 1.4;

/// Alternativa: pode ter no máximo estes metros sem asfalto a mais que a primeira rota.
const maxExtraUnpaved = 50.0;

/// Quanto encarecem, na busca seguinte, as ligações de uma rota já achada.
const _penalty = 1.5;

/// Um trecho isolado com menos pontos que isto não recebe origem nem destino.
const _minComponent = 300;

/// Distância em linha reta, em metros.
double metersBetween(Point a, Point b) {
  const radius = 6371000.0;
  final lat1 = a.lat * math.pi / 180, lat2 = b.lat * math.pi / 180;
  final dLat = lat2 - lat1, dLng = (b.lng - a.lng) * math.pi / 180;
  final h =
      math.pow(math.sin(dLat / 2), 2) +
      math.cos(lat1) * math.cos(lat2) * math.pow(math.sin(dLng / 2), 2);
  return 2 * radius * math.asin(math.min(1, math.sqrt(h)));
}

/// Demora de uma conversão, em segundos, conforme o ângulo em graus (0 = em frente, 180 = meia
/// volta): 7,5 / (1 + e^-(13 × ângulo / 180 - 6,5)). É a curva do perfil de carro do OSRM, o
/// motor do site openstreetmap.org. Seguir em frente custa quase nada; uma curva de 90 graus,
/// 3,75 s.
double turnSeconds(double degrees) =>
    7.5 / (1 + math.exp(-(13 * degrees.abs() / 180 - 6.5)));

/// Direção do segmento de [a] para [b], em graus (aproximação plana, suficiente numa esquina).
double _bearing(Point a, Point b) =>
    math.atan2(
      (b.lng - a.lng) * math.cos(a.lat * math.pi / 180),
      b.lat - a.lat,
    ) *
    180 /
    math.pi;

/// As ruas ligadas entre si: cruzamentos têm a mesma coordenada no arquivo.
class StreetNetwork {
  StreetNetwork(
    Iterable<Street> streets, {
    this.weights = const Weights(),
    this.speeds = const Speeds(),
  }) {
    assert(
      [
        weights.main,
        weights.secondary,
        weights.local,
        weights.unpaved,
      ].every((w) => w >= 1),
    );
    final ids = <(int, int), int>{};
    int node(Point p) =>
        ids.putIfAbsent(((p.lat * 1e5).round(), (p.lng * 1e5).round()), () {
          _points.add(p);
          return _points.length - 1;
        });
    final from = <int>[], to = <int>[];
    final meters = <double>[], cost = <double>[], seconds = <double>[];
    final flags = <int>[];
    void link(int a, int b, double length, Street s) {
      from.add(a);
      to.add(b);
      meters.add(length);
      cost.add(length * weights.of(s.kind, isUnpaved: s.unpaved));
      seconds.add(length * 3.6 / speeds.of(s.kind, isUnpaved: s.unpaved));
      flags.add((s.unpaved ? _unpaved : 0) | (s.kind < 3 ? _major : 0));
    }

    for (final street in streets) {
      var last = -1;
      for (final p in street.points) {
        final here = node(p);
        if (last >= 0 && last != here) {
          final length = metersBetween(_points[last], _points[here]);
          link(last, here, length, street);
          if (!street.oneWay) link(here, last, length, street);
        }
        last = here;
      }
    }

    // Ligações agrupadas pelo ponto de saída (compacto para cidades grandes).
    _first = Int32List(_points.length + 1);
    for (final a in from) {
      _first[a + 1]++;
    }
    for (var i = 0; i < _points.length; i++) {
      _first[i + 1] += _first[i];
    }
    final fill = Int32List.fromList(_first);
    _from = Int32List(from.length);
    _to = Int32List(from.length);
    _meters = Float64List(from.length);
    _cost = Float64List(from.length);
    _seconds = Float64List(from.length);
    _flags = Uint8List(from.length);
    for (var i = 0; i < from.length; i++) {
      final at = fill[from[i]]++;
      _from[at] = from[i];
      _to[at] = to[i];
      _meters[at] = meters[i];
      _cost[at] = cost[i];
      _seconds[at] = seconds[i];
      _flags[at] = flags[i];
    }
    // Vizinhos distintos de cada ponto, sem importar a mão: com 3 ou mais é um cruzamento, e só
    // nele a conversão leva tempo.
    _neighbors = Uint8List(_points.length);
    final seen = <int>{};
    for (var i = 0; i < _to.length; i++) {
      if (!seen.add(_edge(i))) continue;
      if (_neighbors[_from[i]] < 255) _neighbors[_from[i]]++;
      if (_neighbors[_to[i]] < 255) _neighbors[_to[i]]++;
    }
    _snappable = _mainComponents();
  }

  static const _unpaved = 1;
  static const _major = 2;

  final Weights weights;
  final Speeds speeds;
  final _points = <Point>[];
  late final Int32List _first, _from, _to;
  late final Float64List _meters, _cost, _seconds;
  late final Uint8List _flags;

  /// Quantos pontos vizinhos cada ponto tem (para achar os cruzamentos).
  late final Uint8List _neighbors;

  /// Componente de cada ponto onde se pode começar ou terminar (0 = não pode).
  late final Int32List _snappable;

  /// Componentes fortes (Kosaraju, sem recursão): dentro de um deles dá para ir e voltar
  /// respeitando a mão. Trechos em que se entra e não se sai ficam de fora.
  Int32List _mainComponents() {
    final size = _points.length;
    final back = List.generate(size, (_) => <int>[]);
    for (var i = 0; i < _to.length; i++) {
      back[_to[i]].add(_from[i]);
    }
    final seen = Uint8List(size);
    final order = <int>[], stack = <int>[];
    final at = Int32List.fromList(_first);
    for (var start = 0; start < size; start++) {
      if (seen[start] == 1) continue;
      seen[start] = 1;
      stack.add(start);
      while (stack.isNotEmpty) {
        final node = stack.last;
        if (at[node] < _first[node + 1]) {
          final other = _to[at[node]++];
          if (seen[other] == 0) {
            seen[other] = 1;
            stack.add(other);
          }
        } else {
          order.add(stack.removeLast());
        }
      }
    }
    final group = Int32List(size);
    final sizes = <int>[0];
    for (final start in order.reversed) {
      if (group[start] != 0) continue;
      final current = sizes.length;
      var count = 0;
      group[start] = current;
      stack.add(start);
      while (stack.isNotEmpty) {
        count++;
        for (final other in back[stack.removeLast()]) {
          if (group[other] == 0) {
            group[other] = current;
            stack.add(other);
          }
        }
      }
      sizes.add(count);
    }
    final enough = math.min(_minComponent, sizes.fold(0, math.max));
    for (var i = 0; i < size; i++) {
      if (sizes[group[i]] < enough) group[i] = 0;
    }
    return group;
  }

  int? _nearest(Point p, double limit) {
    int? best;
    var distance = limit;
    for (var i = 0; i < _points.length; i++) {
      if (_snappable[i] == 0) continue;
      final d = metersBetween(p, _points[i]);
      if (d <= distance) {
        distance = d;
        best = i;
      }
    }
    return best;
  }

  /// As rotas de carro de [from] até [to], da melhor para a pior, no máximo [max]. Começam e
  /// terminam no ponto de rua mais próximo, a até [snap] metros; o app desenha e conta à parte o
  /// pedaço fora das ruas. Vazio = sem rua perto ou sem ligação. Para oferecer mais opções,
  /// aumente [max]; só vêm as que cumprem os limites.
  List<StreetRoute> routes(
    Point from,
    Point to, {
    int max = 3,
    double snap = 800,
  }) {
    final start = _nearest(from, snap), goal = _nearest(to, snap);
    if (max < 1 || start == null || goal == null) return const [];
    if (_snappable[start] != _snappable[goal]) return const [];
    final penalized = Float64List.fromList(_cost);
    final found = <StreetRoute>[];
    final used = <Set<int>>[];
    for (var attempt = 0; attempt < max * 3 && found.length < max; attempt++) {
      final links = _path(start, goal, penalized);
      if (links == null) break;
      final route = _build(start, links);
      final better = found.isEmpty ? null : found.first;
      final accept =
          better == null ||
          (route.cost <= better.cost * maxCostRatio &&
              route.unpavedMeters <= better.unpavedMeters + maxExtraUnpaved &&
              used.every((other) => _shared(links, other) <= maxShared));
      if (accept) {
        found.add(route);
        used.add({for (final i in links) _edge(i)});
      }
      if (links.isEmpty) break;
      // Encarece o que acabou de ser usado, nos dois sentidos, para a próxima busca variar.
      for (final i in links) {
        final edge = _edge(i);
        for (final node in [_from[i], _to[i]]) {
          for (var j = _first[node]; j < _first[node + 1]; j++) {
            if (_edge(j) == edge) penalized[j] *= _penalty;
          }
        }
      }
    }
    // A primeira achada é a de menor custo; só as outras podem trocar de lugar.
    return found..sort((a, b) => a.cost.compareTo(b.cost));
  }

  /// O trecho entre dois pontos, sem importar o sentido.
  int _edge(int link) {
    final a = _from[link], b = _to[link];
    return a < b ? a * _points.length + b : b * _points.length + a;
  }

  double _shared(List<int> links, Set<int> other) {
    var total = 0.0, same = 0.0;
    for (final i in links) {
      total += _meters[i];
      if (other.contains(_edge(i))) same += _meters[i];
    }
    return total == 0 ? 1 : same / total;
  }

  StreetRoute _build(int start, List<int> links) {
    var meters = 0.0, unpaved = 0.0, major = 0.0, cost = 0.0, seconds = 0.0;
    final nodes = [start, for (final i in links) _to[i]];
    // Conversões nos cruzamentos: só o tempo exibido, o custo não muda.
    for (var i = 1; i + 1 < nodes.length; i++) {
      if (_neighbors[nodes[i]] < 3) continue;
      var angle =
          (_bearing(_points[nodes[i]], _points[nodes[i + 1]]) -
                  _bearing(_points[nodes[i - 1]], _points[nodes[i]]))
              .abs();
      if (angle > 180) angle = 360 - angle;
      seconds += turnSeconds(angle);
    }
    for (final i in links) {
      meters += _meters[i];
      cost += _cost[i];
      seconds += _seconds[i];
      if (_flags[i] & _unpaved != 0) unpaved += _meters[i];
      if (_flags[i] & _major != 0) major += _meters[i];
    }
    return StreetRoute(
      points: [for (final n in nodes) _points[n]],
      meters: meters,
      unpavedMeters: unpaved,
      mainMeters: major,
      cost: cost,
      time: Duration(seconds: seconds.round()),
    );
  }

  /// A* com a linha reta como estimativa (vale porque nenhum peso é menor que 1). Devolve as
  /// ligações percorridas, na ordem; nulo se não há caminho.
  List<int>? _path(int start, int goal, Float64List cost) {
    final target = _points[goal];
    final best = Float64List(_points.length)
      ..fillRange(0, _points.length, double.infinity);
    final came = Int32List(_points.length)..fillRange(0, _points.length, -1);
    final done = Uint8List(_points.length);
    final queue = _Queue()..add(0, start);
    best[start] = 0;
    while (queue.isNotEmpty) {
      final node = queue.take();
      if (node == goal) {
        final links = <int>[];
        for (var at = goal; at != start; at = _from[came[at]]) {
          links.add(came[at]);
        }
        return links.reversed.toList();
      }
      if (done[node] == 1) continue;
      done[node] = 1;
      for (var i = _first[node]; i < _first[node + 1]; i++) {
        final next = _to[i];
        final total = best[node] + cost[i];
        if (total < best[next]) {
          best[next] = total;
          came[next] = i;
          queue.add(total + metersBetween(_points[next], target), next);
        }
      }
    }
    return null;
  }
}

/// Fila de prioridade (monte binário, menor primeiro).
class _Queue {
  final _heap = <(double, int)>[];

  bool get isNotEmpty => _heap.isNotEmpty;

  void add(double priority, int node) {
    var i = _heap.length;
    _heap.add((priority, node));
    while (i > 0) {
      final parent = (i - 1) >> 1;
      if (_heap[parent].$1 <= priority) break;
      _heap[i] = _heap[parent];
      i = parent;
    }
    _heap[i] = (priority, node);
  }

  int take() {
    final node = _heap.first.$2;
    final last = _heap.removeLast();
    if (_heap.isNotEmpty) {
      var i = 0;
      while (true) {
        var child = i * 2 + 1;
        if (child >= _heap.length) break;
        if (child + 1 < _heap.length && _heap[child + 1].$1 < _heap[child].$1) {
          child++;
        }
        if (_heap[child].$1 >= last.$1) break;
        _heap[i] = _heap[child];
        i = child;
      }
      _heap[i] = last;
    }
    return node;
  }
}
