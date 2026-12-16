// ═══════════════════════════════════════════════════════════════════════════
// TESTS ZOOMABLE TABLE v2 — régressions « pages blanches » + scroll v1.
//
//   1. Layout transparent : l'enfant garde ses contraintes d'origine et son
//      rendu identique à ×1 (la v1 posait l'enfant sous contraintes infinies
//      → ErrorWidget → pages blanches de tout le module pédagogie).
//   2. Scroll à UN doigt préservé : vertical (page) ET horizontal (tableau)
//      fonctionnent à ×1 — la v1 (InteractiveViewer) volait le geste.
//   3. Pinch à DEUX doigts : le TABLEAU zoome (échelle > 1) sans casser le
//      reste de la page, et repasse à ×1 sur pinch inverse.
//   4. Tableau large (DataTable-like) rendu complet sous ZoomableTable.
// ═══════════════════════════════════════════════════════════════════════════

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:academia_helm/shared/widgets/zoomable_table.dart';

/// Échelle de rendu courante du contenu (via sa transformée de peinture).
double _paintScale(WidgetTester tester, Key key) {
  final RenderObject ro = tester.renderObject(find.byKey(key));
  final Matrix4 t = (ro as RenderBox).getTransformTo(null);
  return t.getMaxScaleOnAxis();
}

Future<TestGesture> _finger(WidgetTester tester, Offset down) async {
  final TestGesture g = await tester.startGesture(down);
  await tester.pump(kDoubleTapMinTime);
  return g;
}

void main() {
  testWidgets('A. layout transparent : taille et rendu identiques à ×1',
      (WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Column(children: <Widget>[
            const SizedBox(height: 24),
            ZoomableTable(
              child: Container(
                key: const ValueKey<String>('tbl'),
                width: 220,
                height: 120,
                color: Colors.red,
                child: const Center(child: Text('Mes Classes')),
              ),
            ),
          ]),
        ),
      ),
    ));
    await tester.pump();

    expect(find.byKey(const ValueKey<String>('tbl')), findsOneWidget);
    expect(find.text('Mes Classes'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey<String>('tbl'))),
      const Size(220, 120),
    );
    expect(_paintScale(tester, const ValueKey<String>('tbl')), closeTo(1, 0.001));
  });

  testWidgets('B. DataTable large sous ZoomableTable : rendu complet (fin des pages blanches)',
      (WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListView(
          children: <Widget>[
            const Text('3 classe(s) assignée(s)'),
            ZoomableTable(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: const <DataColumn>[
                    DataColumn(label: Text('Classe')),
                    DataColumn(label: Text('Niveau')),
                    DataColumn(label: Text('Effectif')),
                  ],
                  rows: const <DataRow>[
                    DataRow(cells: <DataCell>[
                      DataCell(Text('6ème A')),
                      DataCell(Text('Collège')),
                      DataCell(Text('42')),
                    ]),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ));
    await tester.pump();

    // La v1 (OverflowBox contraintes infinies) faisait planter le DataTable
    // → ErrorWidget → page blanche sous le badge.
    expect(find.byType(ErrorWidget), findsNothing);
    expect(find.text('6ème A'), findsOneWidget);
    expect(find.text('3 classe(s) assignée(s)'), findsOneWidget);
  });

  testWidgets('C. scroll horizontal à 1 doigt préservé (fin du geste volé)',
      (WidgetTester tester) async {
    final ScrollController inner = ScrollController();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ZoomableTable(
          child: SingleChildScrollView(
            controller: inner,
            scrollDirection: Axis.horizontal,
            child: Container(
              key: const ValueKey<String>('tbl'),
              width: 1200,
              height: 200,
              color: Colors.blue,
            ),
          ),
        ),
      ),
    ));
    await tester.pump();

    // Drag à UN doigt (plusieurs moves, comme un vrai doigt) → le tableau
    // défile. NB : avec un recognizer ancêtre, le premier move passe dans le
    // slop (comportement Flutter standard, identique à un SV dans une
    // ListView) — les moves suivants défilent.
    final TestGesture g = await _finger(tester, const Offset(400, 100));
    for (int i = 0; i < 5; i++) {
      await g.moveBy(const Offset(-60, 0));
      await tester.pump();
    }
    await g.up();
    await tester.pumpAndSettle();

    expect(inner.offset.abs(), greaterThan(100),
        reason: 'le scroll horizontal interne doit fonctionner à ×1');
    expect(_paintScale(tester, const ValueKey<String>('tbl')), closeTo(1, 0.001),
        reason: 'un seul doigt ne doit PAS zoomer');
  });

  testWidgets('D. pinch à 2 doigts : LE TABLEAU zoome, puis revient à ×1',
      (WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 400,
            height: 300,
            child: ZoomableTable(
              child: Container(
                key: const ValueKey<String>('tbl'),
                width: 400,
                height: 300,
                color: Colors.green,
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();

    // Pincement d'écartement (2 doigts qui s'éloignent) → zoom > 1.
    // NB : la table occupe x ∈ [200, 600] (SizedBox 400×300 centré).
    final TestGesture p1 = await _finger(tester, const Offset(250, 150));
    final TestGesture p2 = await _finger(tester, const Offset(350, 150));
    await p1.moveBy(const Offset(-50, 0));
    await p2.moveBy(const Offset(50, 0));
    await tester.pump();
    await p1.up();
    await p2.up();
    await tester.pump();

    expect(_paintScale(tester, const ValueKey<String>('tbl')), greaterThan(1.5),
        reason: 'le pinch à 2 doigts doit zoomer le tableau lui-même');

    // Pinch inverse → retour à ×1 (doigts DANS la zone x ∈ [200, 600]).
    final TestGesture q1 = await _finger(tester, const Offset(240, 150));
    final TestGesture q2 = await _finger(tester, const Offset(360, 150));
    await q1.moveBy(const Offset(60, 0));
    await q2.moveBy(const Offset(-60, 0));
    await tester.pump();
    await q1.up();
    await q2.up();
    await tester.pump();

    expect(_paintScale(tester, const ValueKey<String>('tbl')), closeTo(1, 0.001),
        reason: 'le pinch inverse doit réinitialiser le zoom');
  });

  testWidgets('E. zoomé : bouton « Taille normale » présent, double-tap reset',
      (WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 400,
            height: 300,
            child: ZoomableTable(
              child: Container(
                key: const ValueKey<String>('tbl'),
                width: 400,
                height: 300,
                color: Colors.green,
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();

    final TestGesture p1 = await _finger(tester, const Offset(250, 150));
    final TestGesture p2 = await _finger(tester, const Offset(350, 150));
    await p1.moveBy(const Offset(-60, 0));
    await p2.moveBy(const Offset(60, 0));
    await tester.pump();
    await p1.up();
    await p2.up();
    await tester.pump();

    // Pastille de réinitialisation visible quand zoomé.
    expect(find.text('Taille normale'), findsOneWidget);

    // (a) Tap sur la pastille → retour à ×1, la pastille disparaît.
    await tester.tap(find.text('Taille normale'));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(_paintScale(tester, const ValueKey<String>('tbl')), closeTo(1, 0.001));
    expect(find.text('Taille normale'), findsNothing);

    // (b) Re-zoom puis double-tap sur la ZONE (l'enfant ignore les pointeurs
    //     quand zoomé → le reset passe par le recognizer du wrapper).
    final TestGesture r1 = await _finger(tester, const Offset(250, 150));
    final TestGesture r2 = await _finger(tester, const Offset(350, 150));
    await r1.moveBy(const Offset(-60, 0));
    await r2.moveBy(const Offset(60, 0));
    await tester.pump();
    await r1.up();
    await r2.up();
    await tester.pump();
    expect(_paintScale(tester, const ValueKey<String>('tbl')), greaterThan(1.5));

    await tester.tapAt(const Offset(400, 300));
    await tester.pump(kDoubleTapMinTime);
    await tester.tapAt(const Offset(400, 300));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(_paintScale(tester, const ValueKey<String>('tbl')), closeTo(1, 0.001));
    expect(find.text('Taille normale'), findsNothing);
  });
}
