import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:test/test.dart';

final class _Trace extends DecisionTrace {
  _Trace(String ref, List<TraceLine> lines) : super(ref, lines, const []);
  @override
  String hash() => 'content';
}

void main() {
  test('authz construction rejects ambiguous scopes and actor tiers', () {
    expect(() => Subject('u', '', const []), throwsArgumentError);
    expect(() => ResourceRef('x', 'r', ''), throwsArgumentError);
    expect(() => AuthzContext(actorKind: 'planner'), throwsArgumentError);
    expect(() => AuthzContext(aiTier: 1), throwsArgumentError);
    expect(() => AuthzContext(actorKind: 'ai', aiTier: 4), throwsArgumentError);
    expect(ResourceRef('ref.currency', 'RUB', null).orgId, isNull);
  });
  test(
    'decision evidence is nonempty and denied obligations cannot execute',
    () {
      final empty = _Trace('r', const []);
      expect(
        () => Decision(Effect.allow, 'allow', empty),
        throwsArgumentError,
      );
      final trace = _Trace('r', const [
        TraceLine(step: 'deny', kind: 'ability', refId: 'deny.no_ability'),
      ]);
      expect(
        () => Decision(Effect.deny, 'deny.no_ability', trace, const [
          ConfirmObligation(),
        ]),
        throwsArgumentError,
      );
      expect(
        () => Obligation.fromKind('executeArbitraryCode'),
        throwsArgumentError,
      );
    },
  );
  test(
    'nested values are frozen before a trusted input leaves the resolver',
    () {
      final nested = <String, Object?>{'amount_minor': 1};
      final resource = ResourceRef('x', 'r', 'o', {'ext': nested});
      nested['amount_minor'] = 99;
      expect((resource.attrs['ext']! as Map)['amount_minor'], 1);
      expect(
        () => (resource.attrs['ext']! as Map)['amount_minor'] = 2,
        throwsUnsupportedError,
      );
    },
  );
}
