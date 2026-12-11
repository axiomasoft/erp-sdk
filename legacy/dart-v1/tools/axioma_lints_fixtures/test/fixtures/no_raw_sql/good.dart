class NotDrift {
  void customStatement(String sql) {}
}

void ok() => NotDrift().customStatement('SELECT 1'); // не drift — линта нет
