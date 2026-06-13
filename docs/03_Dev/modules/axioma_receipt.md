---
type: module-spec
project: AxiomaErpSdk
module: axioma_receipt
layer: Hardware
deps: [axioma_core, axioma_utils]
created: 2026-06-11
updated: 2026-06-11
---

# axioma_receipt

**Ответственность:** нефискальная печать — генерация ESC/POS команд для термопринтеров. Не зависит от ОС и драйвера; фискальная регистрация — отдельный модуль [[axioma_fiscal]].

## A. EscPosGenerator

```dart
final generator = EscPosGenerator(paper: PaperWidth.mm80);

final bytes        = generator.generateReceipt(ReceiptTemplate(...)); // пречек / товарный чек
final kitchenBytes = generator.generateKitchenTicket(order);          // кухонный талон
final drawerBytes  = generator.openCashDrawer();                      // импульс на денежный ящик
```

Выход — чистый `Uint8List`: один генератор обслуживает любой транспорт и любую ОС (Windows-касса, Android-планшет официанта, Linux-терминал).

## B. ReceiptTemplate

```dart
final template = ReceiptTemplate(
  header: [Line.center(org.name), Line.center(org.address)],
  items: order.items.map((i) => ItemLine(i.title, i.qty, i.total)),  // Money.formatted()
  footer: [Line.qr(feedbackUrl), Line.center('Спасибо!')],
);
```

Шаблон декларативен: модуль описывает структуру, генератор сам решает переносы и ширину под 57/80 мм. Кухонный талон — отдельный шаблон: крупный шрифт, номер стола, модификаторы, время.

## C. PrinterAdapter

```dart
abstract class PrinterAdapter {
  Future<void> send(Uint8List bytes);
  Future<PrinterStatus> status();      // бумага, крышка, оффлайн
}

class UsbPrinterAdapter implements PrinterAdapter { ... }
class NetworkPrinterAdapter implements PrinterAdapter { ... }  // TCP 9100
class BluetoothPrinterAdapter implements PrinterAdapter { ... }
```

Маршрутизация печати — на уровне продукта: чек на кассовый принтер, талон на кухонный, по категории блюда (горячий цех / бар).

## D. Кириллица и форматы

- Кодировки: UTF-8 (современные принтеры) и **CP866** (парк легаси-техники) — выбор per-устройство в настройках адаптера.
- Ширина ленты: 57 мм (32 симв.) и 80 мм (48 симв.); генератор пересчитывает раскладку автоматически.
- Самотестирование: `generator.testPage()` — диагностика кодировки/ширины при подключении нового принтера.

## Используют

[[AiResto]] — пречеки, кухонные талоны, денежный ящик; печать гостевых счетов в зале. [[AiFina]] не использует (нет POS-контура).
