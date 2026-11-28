class PlainItems {
  const PlainItems(); // без @Temporal
}

class FakeDb {
  void update(Object table) {}
}

void ok(FakeDb db) => db.update(const PlainItems()); // не temporal — линта нет
