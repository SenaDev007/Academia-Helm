import 'package:flutter_test/flutter_test.dart';

import 'package:academia_helm/shared/utils/eval_labels.dart';

/// ⭐ 2026-12-18 — Règle promoteur : le mois d'une évaluation = mois de sa
/// DATE DE FIN (une évaluation du mois de novembre peut démarrer le
/// 30 octobre), et 2 évaluations mensuelles d'une même famille ne partagent
/// jamais un mois (EM1 = octobre ⇒ EM2 = novembre).
void main() {
  group('Attribution du mois des évaluations', () {
    test('S1 — cas réel : EM2 du 30 oct au 2 nov = mois de novembre', () {
      final Map<String, String> labels = buildEvalLabelsForScope(<EvalMonthInput>[
        const EvalMonthInput(
            code: 'EM1',
            name: 'Évaluation mensuelle 1',
            evaluationDate: '2026-10-05',
            startDate: '2026-10-05',
            endDate: '2026-10-07'),
        const EvalMonthInput(
            code: 'EM2',
            name: 'Évaluation mensuelle 2',
            evaluationDate: '2026-10-30',
            startDate: '2026-10-30',
            endDate: '2026-11-02'),
        const EvalMonthInput(
            code: 'EC',
            name: 'Évaluation certificative',
            evaluationDate: '2026-11-27',
            startDate: '2026-11-27',
            endDate: '2026-11-29'),
      ]);
      expect(labels['EM1'], "Évaluation mensuelle 1 – mois d'octobre 2026");
      expect(labels['EM2'], 'Évaluation mensuelle 2 – mois de novembre 2026');
      expect(labels['EC'], 'Évaluation certificative – mois de décembre 2026');
    });

    test('S2 — 2e évaluation entièrement en octobre → poussée en novembre', () {
      final Map<String, String> labels = buildEvalLabelsForScope(<EvalMonthInput>[
        const EvalMonthInput(
            code: 'EM1',
            name: 'Évaluation mensuelle 1',
            evaluationDate: '2026-10-02',
            endDate: '2026-10-03'),
        const EvalMonthInput(
            code: 'EM2',
            name: 'Évaluation mensuelle 2',
            evaluationDate: '2026-10-26',
            endDate: '2026-10-28'),
      ]);
      expect(labels['EM1'], "Évaluation mensuelle 1 – mois d'octobre 2026");
      expect(labels['EM2'], 'Évaluation mensuelle 2 – mois de novembre 2026');
    });

    test('S3 — INT et DS (familles différentes) peuvent partager un mois', () {
      final Map<String, String> labels = buildEvalLabelsForScope(<EvalMonthInput>[
        const EvalMonthInput(
            code: 'INT1',
            name: 'Interrogation écrite 1',
            evaluationDate: '2026-10-10',
            endDate: '2026-10-10'),
        const EvalMonthInput(
            code: 'DS1',
            name: 'Devoir surveillé 1',
            evaluationDate: '2026-10-14',
            endDate: '2026-10-15'),
      ]);
      expect(labels['INT1'], "Interrogation écrite 1 – mois d'octobre 2026");
      expect(labels['DS1'], "Devoir surveillé 1 – mois d'octobre 2026");
    });

    test('S4 — passage décembre → janvier', () {
      final Map<String, String> labels = buildEvalLabelsForScope(<EvalMonthInput>[
        const EvalMonthInput(
            code: 'EM1',
            name: 'Évaluation mensuelle 1',
            evaluationDate: '2026-12-02',
            endDate: '2026-12-04'),
        const EvalMonthInput(
            code: 'EM2',
            name: 'Évaluation mensuelle 2',
            evaluationDate: '2026-12-28',
            endDate: '2027-01-02'),
      ]);
      expect(labels['EM1'], 'Évaluation mensuelle 1 – mois de décembre 2026');
      expect(labels['EM2'], 'Évaluation mensuelle 2 – mois de janvier 2027');
    });

    test('S5 — piste EN : libellé anglais', () {
      final Map<String, String> labels = buildEvalLabelsForScope(
        <EvalMonthInput>[
          const EvalMonthInput(
              code: 'FIRST_CA',
              name: 'First CA',
              evaluationDate: '2026-09-28',
              startDate: '2026-09-28',
              endDate: '2026-10-02'),
          const EvalMonthInput(
              code: 'SECOND_CA',
              name: 'Second CA',
              evaluationDate: '2026-10-29',
              startDate: '2026-10-29',
              endDate: '2026-11-02'),
        ],
        isEn: true,
      );
      expect(labels['FIRST_CA'], 'First CA – October 2026');
      expect(labels['SECOND_CA'], 'Second CA – November 2026');
    });

    test('S6 — sans endDate : repli sur evaluationDate', () {
      final DateTime? d = evalEffectiveDateOf(evaluationDate: '2026-10-15');
      expect(d, isNotNull);
      expect(evalMonthLabelOf(d!), "mois d'octobre 2026");
    });

    test('S7 — aucune date : pas de libellé de mois', () {
      final Map<String, String> labels = buildEvalLabelsForScope(<EvalMonthInput>[
        const EvalMonthInput(code: 'EM1', name: 'Évaluation mensuelle 1'),
      ]);
      expect(labels['EM1'], 'Évaluation mensuelle 1');
    });
  });
}
