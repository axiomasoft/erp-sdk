// Keep independently inspectable setup and mutation steps in security tests.
var _counter = 0;
String newRef() => (++_counter).toRadixString(32).padLeft(26, '0');
