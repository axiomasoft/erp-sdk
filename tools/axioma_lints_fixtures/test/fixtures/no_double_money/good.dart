class Money {
  final int minor; // копейки как int — канонический паттерн ADR-008
  const Money(this.minor);
}

class Invoice {
  final Money amount;
  const Invoice(this.amount);
}

int taxOf(int baseMinor) => baseMinor ~/ 5;
