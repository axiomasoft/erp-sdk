---
id: D64
status: accepted
date: 2026-09-27
item: P7.4
items: [P7.4]
supersedes: []
superseded_by: null
---

## Решение

«так тогда доделывай все, что можешь в этой сессии поэтому пункту. Если
доделал, то закрывай его с отклонениями. И давай инфу по новой сесии».
Физической кассы длительное время не будет. Это явное изменение terminal
admission P7.4: после GREEN всех локальных SDK проверок закрыть item
`closed-deviations`, сохранив внешнюю приёмку pending. Предыдущее требование
не закрывать весь item до donor receipt заменено этим решением; hardware
и продуктовая готовность не становятся GREEN.

## Отклонения и продолжение

- AiResto M2.5: нет pinned accepted build, donor acceptance и физического
  АТОЛ/ФН стенда. Gate остаётся у AiResto в ERP-GATE-01_dependency_gate.md.
- Native smoke подтверждает version/create/destroy/worker ABI без устройства;
  correction/marking wire проверены по официальной документации SDK и fixtures,
  но не выполнены на аппаратном стенде. Дробные маркированные позиции требуют
  отдельного reviewed profile и отклоняются до submission.
- Stock ATOL JSON не доказывает исходный business key/hash после lost response:
  queryReceipt возвращает unknown, повтор запрещён, требуется manual recovery.
- G1–G10 используют явный illustrative dev-seed; это не production RU content,
  юридическое/экспертное review или замена внешних X5 receipts.
- D63 и изменение этого item требуют свежего whole-plan finish/audit;
  прежний GREEN fingerprint не переносится. До него не запускать новый item.

Новая сессия явно запрошена владельцем. Следующий шаг — refresh design finish,
затем audit текущего fingerprint и P7.5 по его Routing. Код AiResto, live
платежи, реальные фискальные операции, push/deploy не авторизованы.

## Почему

Длительное отсутствие кассы не должно останавливать независимую SDK разработку.
Локальные software evidence отделены от внешней аппаратной/продуктовой приёмки.
Явное closed-deviations сохраняет проверенные результаты и не снимает product
release gate. Требование качества исключает придумывание hardware evidence.
