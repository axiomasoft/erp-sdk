import 'package:axioma_fixture_dep/axioma_fixture_dep.dart'; // баррел чужого — можно
import 'package:axioma_lints_fixtures/src/own_private.dart'; // СВОЙ src — можно

void use() {
  publicHelper();
  ownPrivate();
}
