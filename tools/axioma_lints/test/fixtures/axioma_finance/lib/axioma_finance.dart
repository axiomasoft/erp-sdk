export 'src/relay.dart' show BadGeneric, BadInherited, GoodApi;
export 'src/leaks.dart' hide HiddenBad, BadGeneric, BadInherited;

// expect_lint: axioma_no_dynamic_public
dynamic publicResult() => 1;

dynamic _privateResult() => 1;

class PublicApi {
  // expect_lint: axioma_no_dynamic_public
  PublicApi(dynamic value);
}

// expect_lint: axioma_no_dynamic_public
typedef PublicCallback = dynamic Function(int value);
