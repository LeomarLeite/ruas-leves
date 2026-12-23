// Copyright (c) 2026 Leomar Leite (ruas-leves).
// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at
// https://mozilla.org/MPL/2.0/.

// Testes da regra de rota com ruas inventadas, sem dependências:
//     dart run referencia/dart/rotas_test.dart

import 'dart:io';

import 'rotas.dart';

var _failed = 0;

void check(String name, bool ok) {
  if (ok) return;
  _failed++;
  stderr.writeln('FALHOU: $name');
}

/// Ponto a [north] e [east] graus da origem dos testes (0,001 grau = cerca de 110 m).
Point at(double north, double east) => (lat: -10 + north, lng: -48 + east);

final a = at(0, 0), b = at(0, 0.01);

/// Rua de A até B passando a [north] graus da linha reta (0 = a própria reta).
Street road(
  int kind,
  double north, {
  bool unpaved = false,
  bool oneWay = false,
}) => Street(
  kind,
  north == 0 ? [a, b] : [a, at(north, 0.002), at(north, 0.008), b],
  unpaved: unpaved,
  oneWay: oneWay,
);

/// Se a rota passa a norte (1), a sul (-1) ou pela reta (0).
double side(StreetRoute r) =>
    r.points.length == 2 ? 0 : (r.points[1].lat + 10).sign;

List<StreetRoute> ask(
  List<Street> streets, {
  Point? from,
  Point? to,
  int max = 3,
}) => StreetNetwork(streets).routes(from ?? a, to ?? b, max: max);

void main() {
  var routes = ask([road(3, 0), road(1, 0.001)]);
  check(
    'vai pela principal, não pela local mais curta',
    side(routes.first) == 1,
  );
  check('a mais curta não vira alternativa', routes.length == 1);
  check(
    'conta os metros em via principal',
    routes.first.mainMeters == routes.first.meters,
  );

  routes = ask([road(1, 0, unpaved: true), road(3, 0.002)]);
  check(
    'rodovia sem asfalto perde para a local pavimentada',
    side(routes.first) == 1,
  );
  check('sem asfalto não é alternativa', routes.length == 1);
  check('nada sem asfalto', routes.first.unpavedMeters == 0);

  routes = ask([road(3, 0, unpaved: true)]);
  check('sem asfalto quando é o único caminho', routes.length == 1);
  check(
    'e diz quantos metros',
    routes.first.unpavedMeters == routes.first.meters,
  );

  routes = ask([
    road(1, 0.001),
    road(1, -0.0012),
    road(2, 0.0015),
    road(1, 0, unpaved: true),
  ]);
  check('três opções', routes.length == 3);
  check(
    'da melhor para a pior',
    routes[0].cost <= routes[1].cost && routes[1].cost <= routes[2].cost,
  );
  check(
    'cada uma por uma via',
    {for (final r in routes) r.points[1]}.length == 3,
  );
  check('nenhuma sem asfalto', routes.every((r) => r.unpavedMeters == 0));
  check(
    'respeita o máximo pedido',
    ask([road(1, 0.001), road(1, -0.0012)], max: 1).length == 1,
  );

  routes = ask([road(1, 0.001), road(1, 0.01)]);
  check('volta grande demais não é alternativa', routes.length == 1);

  // Ida pela reta (mão única de A para B); a volta tem de usar a outra.
  final loop = [
    road(1, 0, oneWay: true),
    Street(3, [b, at(0.002, 0.005), a], oneWay: true),
  ];
  check('mão única: ida pela reta', ask(loop).first.points.length == 2);
  check(
    'mão única: volta por fora',
    ask(loop, from: b, to: a).first.points.length == 3,
  );

  final islands = [
    road(1, 0),
    Street(1, [at(0.1, 0), at(0.1, 0.01)]),
  ];
  check('sem ligação', ask(islands, to: at(0.1, 0)).isEmpty);
  check('longe de qualquer rua', ask([road(1, 0)], to: at(0.5, 0.5)).isEmpty);
  check('sem ruas', ask(const []).isEmpty);

  // 1.094 m: a 60 km/h são cerca de 66 s; sem asfalto, a 15 km/h, cerca de 263 s.
  check('tempo na principal', ask([road(1, 0)]).first.time.inSeconds == 66);
  check(
    'tempo sem asfalto',
    ask([road(3, 0, unpaved: true)]).first.time.inSeconds == 263,
  );
  final fast = StreetNetwork([road(1, 0)], speeds: const Speeds(main: 120));
  check(
    'velocidade configurável',
    fast.routes(a, b).first.time.inSeconds == 33,
  );

  final many = [for (var i = 1; i <= 6; i++) road(1, 0.001 + i * 0.0001)];
  check('três por padrão', StreetNetwork(many).routes(a, b).length == 3);
  check('mais quando pedidas', ask(many, max: 6).length == 6);

  routes = ask([road(1, 0)], to: a);
  check(
    'origem igual ao destino',
    routes.length == 1 && routes.first.meters == 0,
  );

  // Conversões: só nos cruzamentos (3 ou mais vizinhos) e só no tempo exibido.
  check('seguir em frente quase não demora', turnSeconds(0) < 0.02);
  check('curva de 90 graus: 3,75 s', (turnSeconds(90) - 3.75).abs() < 1e-9);
  check('meia volta: perto de 7,5 s', (turnSeconds(180) - 7.5).abs() < 0.02);
  check(
    'esquerda e direita demoram igual',
    turnSeconds(-90) == turnSeconds(90),
  );
  check(
    'quanto mais fechada, mais demora',
    turnSeconds(30) < turnSeconds(90) && turnSeconds(90) < turnSeconds(150),
  );

  final c = at(0, 0.005), d = at(0.005, 0.005), south = at(-0.005, 0.005);
  final bend = [
    Street(1, [a, c]),
    Street(1, [c, d]),
  ];
  final cross = [
    ...bend,
    Street(1, [c, south]),
  ];
  final base =
      (metersBetween(a, c) + metersBetween(c, d)) * 3.6 / 60; // segundos
  final plain = ask(bend, from: a, to: d).first;
  final turning = ask(cross, from: a, to: d).first;
  check(
    'curva numa esquina sem outra rua não soma tempo',
    plain.time.inSeconds == base.round(),
  );
  check(
    'curva de 90 graus num cruzamento soma 3,75 s',
    turning.time.inSeconds == (base + 3.75).round(),
  );
  check(
    'a conversão muda só o tempo, não o custo',
    turning.cost == plain.cost && turning.meters == plain.meters,
  );
  final e = at(0, 0.01);
  final straight = ask(
    [
      Street(1, [a, c, e]),
      Street(1, [c, d]),
    ],
    from: a,
    to: e,
  ).first;
  check(
    'seguir em frente no cruzamento não soma tempo',
    straight.time.inSeconds == (metersBetween(a, e) * 3.6 / 60).round(),
  );

  if (_failed > 0) exit(1);
  stdout.writeln('regra de rota: todos os testes passaram');
}
