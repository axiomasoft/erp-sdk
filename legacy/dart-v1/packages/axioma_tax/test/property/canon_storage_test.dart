@Tags(['property'])
library;

import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:kiri_check/kiri_check.dart';
import 'package:kiri_check/stateful_test.dart';
import 'package:test/test.dart';

import '../../../axioma_data/test/support/harness.dart' as data;
import '../golden/support.dart';
import '../support/domain.dart' show TestIds;
import 'support/gen.dart';

TaxCalculationRepository repository(GoldenHost host) =>
    TaxCalculationRepository(
      storage: host.fixture.db.forOrganization(data.orgA).taxCalculations,
      clock: host.fixture.clock,
      ids: TestIds()..counter = 1000000,
    );
Map<String, Object?> caseInput(int amount, {String date = '2026-01-05'}) => {
  'date': date,
  'amount_minor': amount,
  'tax_codes': ['demo-vat'],
};
void main() {
  property('§9.2 PT-2 Диалект-паритет', () async {
    final sqlite = await GoldenHost.open(postgres: false);
    addTearDown(sqlite.close);
    final pg = await GoldenHost.open(postgres: true);
    addTearDown(pg.close);
    samples(genMoneyMinor(), (amount) async {
      final c = caseInput(amount);
      expect(await sqlite.run(c), await pg.run(c));
      expect(
        (await sqlite.resolve(sqlite.facts(c))).rulesetHash,
        (await pg.resolve(pg.facts(c))).rulesetHash,
      );
    });
  });
  property('§9.2 PT-3 Replay', () async {
    final hosts = [
      await GoldenHost.open(postgres: false),
      await GoldenHost.open(postgres: true),
    ];
    for (final host in hosts) {
      addTearDown(host.close);
      await host.retro();
    }
    final repositories = hosts.map(repository).toList();
    samples(genMoneyMinor(), (amount) async {
      for (var i = 0; i < hosts.length; i++) {
        final host = hosts[i];
        final f = host.facts(caseInput(amount));
        final rs = await host.resolve(f, knowledgeAt: DateTime.utc(2026, 6));
        final original = calculate(ruleset: rs, facts: f);
        final id = await repositories[i].save(facts: f, result: original);
        final saved = (await repositories[i].read(id))!;
        final historical = await host.resolve(
          saved.facts,
          knowledgeAt: saved.result.trace.rulesetKnowledgeAt,
        );
        final replay = calculate(ruleset: historical, facts: saved.facts);
        expect(replay.amountsPerTax, saved.result.amountsPerTax);
        expect(replay.trace.traceHash, saved.result.trace.traceHash);
      }
    });
  });
  property('§9.2 PT-13 Ретро-нейтральность', () {
    for (final pg in [false, true]) {
      runBehavior(
        RetroBehavior(postgres: pg),
        seed: propertySeed,
        maxCycles: propertyExamples,
        maxSteps: 6,
      );
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}

final class RetroModel {
  int documents = 0;
}

final class SavedSnapshot {
  SavedSnapshot(this.saved, this.bytes);
  final PersistedTaxCalculation saved;
  final String bytes;
}

final class RetroSystem {
  RetroSystem(this.host, this.repo);
  final GoldenHost host;
  final TaxCalculationRepository repo;
  final saved = <SavedSnapshot>[];
  Future<String> bytes(String id) async {
    final row = (await host.fixture.db
        .forOrganization(data.orgA)
        .taxCalculations
        .read(id))!;
    return CanonicalJson.canonicalize({
      'header': row.header,
      'steps': row.steps,
    });
  }
}

final class RetroBehavior extends Behavior<RetroModel, RetroSystem> {
  RetroBehavior({required this.postgres});
  final bool postgres;
  late GoldenHost host;
  late TaxCalculationRepository repo;
  @override
  Future<void> setUpAll() async {
    host = await GoldenHost.open(postgres: postgres);
    repo = repository(host);
  }

  @override
  Future<void> tearDownAll() => host.close();
  @override
  RetroModel initialState() => RetroModel();
  @override
  RetroSystem createSystem(RetroModel model) => RetroSystem(host, repo);
  @override
  void destroySystem(RetroSystem system) {}
  @override
  List<Command<RetroModel, RetroSystem>> generateCommands(RetroModel state) => [
    Action<RetroModel, RetroSystem, int, int>(
      'persist three document snapshots',
      integer(min: 100, max: 10000000),
      nextState: (s, amount) => s.documents += 3,
      run: (sys, amount) async {
        for (final date in ['2025-12-31', '2026-01-01', '2026-01-05']) {
          final f = sys.host.facts(caseInput(amount, date: date));
          final rs = await sys.host.resolve(f);
          final result = calculate(ruleset: rs, facts: f);
          final id = await sys.repo.save(facts: f, result: result);
          sys.saved.add(
            SavedSnapshot((await sys.repo.read(id))!, await sys.bytes(id)),
          );
        }
        return sys.saved.length;
      },
      postcondition: (s, amount, count) => count == s.documents + 3,
    ),
    Action0<RetroModel, RetroSystem, bool>(
      'apply retro then diff and replay immutable snapshots',
      precondition: (s) => s.documents > 0,
      nextState: (s) {},
      run: (sys) async {
        await sys.host.retro();
        final changed = <String>{};
        final expected = <String>{};
        for (final snapshot in sys.saved) {
          final saved = snapshot.saved;
          if (saved.facts.dates.docDate.year >= 2026) expected.add(saved.id);
          final current = calculate(
            ruleset: await sys.host.resolve(saved.facts),
            facts: saved.facts,
          );
          if (current.trace.traceHash != saved.result.trace.traceHash) {
            changed.add(saved.id);
          }
          expect(await sys.bytes(saved.id), snapshot.bytes);
          final historical = await sys.host.resolve(
            saved.facts,
            knowledgeAt: saved.result.trace.rulesetKnowledgeAt,
          );
          expect(
            calculate(ruleset: historical, facts: saved.facts).trace.traceHash,
            saved.result.trace.traceHash,
          );
        }
        expect(changed, expected);
        return true;
      },
      postcondition: (s, ok) => ok,
    ),
  ];
}
