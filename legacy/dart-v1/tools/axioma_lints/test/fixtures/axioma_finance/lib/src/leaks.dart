class BadGeneric {
  List<Map<String, dynamic>> read() => [];
}

class _Inherited {
  dynamic get leaked => null;
}

class BadInherited extends _Inherited {}

class HiddenBad {
  dynamic value;
}

dynamic _private() => null;
final inferredDynamic = _private();
typedef BadAlias = (String, {dynamic value}) Function();

class BadConstructor {
  BadConstructor(value);
}

Map rawCollection() => {};

class GoodApi {
  Map<String, Object?> read() => {};
  Object? callback(Object? Function(int) fn) => fn(1);
}
