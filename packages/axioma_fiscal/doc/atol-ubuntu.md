# АТОЛ ДТО для Ubuntu: подготовка SDK и установка

Проверенная локальная среда: Ubuntu 24.04.5 LTS, x86_64 (Debian architecture amd64).
Получен официальный архив ДТО **10.10.9.0**, скачанный владельцем:
`/home/vostrikov/soft/10.10.9.0.zip`. Это пин проекта, не утверждение о последней
версии. Linux amd64 library/header найдены и проверены без системной установки.

Производитель указывает поддержку Linux и направляет к integration.atol.ru:
[официальная страница ДККТ 10](https://www.atol.ru/company/service-support/dkkt10-platforma5/).
[Официальный центр загрузок](https://fs.atol.ru/SitePages/Центр%20загрузки.aspx)
и [интеграционная документация](https://integration.atol.ru/api/).
Каталог не открылся из среды агента, а integration.atol.ru вернул challenge.
Владелец открыл ПО → ДТО → 10.x и скачал «полный архив» 10.10.9.0.

## 1. Скачать официальный архив

В центре загрузок: ПО → ДТО → 10.x. Выбрать **10.10.9.0**, Linux **deb**, **x64/amd64**.
Нужны интеграционный SDK/header `libfptr10.h` и библиотека `libfptr10.so*` того же
релиза и архитектуры. Для генерации Dart bindings касса и GUI не нужны.
Если указанного релиза нет, не подменять его молча: потребуется проверить другой
пин, header, API и совместимость драйвера отдельным решением.

Распаковать скачанный архив в отдельный каталог, например:
`$HOME/Downloads/atol-dto-10.10.9.0`. Сохранить исходный архив и вычислить SHA-256.
Команды ниже используют фактические пути; замените строки `/absolute/path/...`.

```bash
sha256sum /absolute/path/to/official-atol-archive.zip
find "$HOME/Downloads/atol-dto-10.10.9.0" -type f \( -name '*.deb' -o -name 'libfptr10.h' -o -name 'libfptr10.so*' \)
```

## 2. Для разработки: извлечь SDK без установки в систему

Сначала посмотреть точные имя, версию и архитектуру пакета. Стандартные команды
Debian работают с локальным `.deb`; конкретное имя файла берётся из архива.

```bash
ATOL_DEB='/absolute/path/to/libfptr10-package-amd64.deb'
dpkg-deb -f "$ATOL_DEB" Package Version Architecture Depends
dpkg-deb --contents "$ATOL_DEB"
ATOL_SDK_DIR="$HOME/.local/share/atol/dto-10.10.9.0-amd64"
mkdir -p "$ATOL_SDK_DIR"
dpkg-deb --extract "$ATOL_DEB" "$ATOL_SDK_DIR"
find "$ATOL_SDK_DIR" -type f \( -name 'libfptr10.h' -o -name 'libfptr10.so*' \)
```

`dpkg-deb --extract` не запускает установочные scripts, не требует sudo и не
обращается к устройству. Если header отсутствует, взять интеграционный SDK/include
из того же официального архива. Один `.so` без header недостаточен для ffigen.

Для генератора нужен libclang development package. В текущей системе найдены
libclang1-18/libclang-cpp18, но clang executable не найден. Установка инструментов:

```bash
sudo apt update
sudo apt install clang libclang-dev unzip
clang --version
```

Bindings должны генерироваться **из найденного официального header**, с сохранением
его SHA-256, версии SDK и версии генератора. Ручные FFI signatures/constants запрещены.
Генератор — `tool/generate_bindings.sh` / `tool/generate_bindings.py`.
Его зависимости изолированы
в `tool/bindings_generator` с отдельным lockfile: версия ffigen не меняет
зависимости основного Dart/Flutter workspace. После проверки происхождения header:

```bash
export ATOL_DTO_VERSION=10.10.9.0
export ATOL_DTO_HEADER='/absolute/path/to/libfptr10.h'
export ATOL_DTO_HEADER_SHA256="$(sha256sum "$ATOL_DTO_HEADER" | cut -d ' ' -f 1)"
python3 packages/axioma_fiscal/tool/generate_bindings.py
```

Запускать из корня SDK с Dart в PATH. SHA-256 фиксирует выбранный файл;
сам по себе он не подтверждает происхождение SDK. Генератор сохраняет provenance,
но проверку native ABI и оборудования оставляет pending. На данный момент
bindings сгенерированы и no-device ABI smoke PASS. Hardware smoke не выполнен.

### Проверенные пути из полученного архива

- `10.10.9.0/include/libfptr10.h`
- `10.10.9.0/linux-x64/libfptr10.so`
- `10.10.9.0/installer/deb/libfptr10_10.10.9.0_amd64.deb`
- `10.10.9.0/doc/docs.zip` — официальная интеграционная документация offline.

Извлечены в `/home/vostrikov/soft/atol-sdk-10.10.9.0`. Архив SHA-256:
`3b4967dcb3e1b9601cabf28db6cbc393d1c7bb5512274ad594baddb6be178c92`.
Точные hashes header/library — `plans/archive/ERP-IMPL/artifacts/P7.4/atol-sdk.json`.

### Собрать отдельный native worker

Dart isolate не защищает приложение от native segfault. Адаптер запускает
отдельный host-enrolled executable; settings передаются по private stdin/stdout,
не в argv. Один serial isolate/handle находится внутри этого процесса (ADR-107).

```bash
dart compile exe packages/axioma_fiscal/tool/atol_worker.dart \
  -o /home/vostrikov/soft/atol-sdk-10.10.9.0/axioma_atol_worker
export ATOL_DTO_LIBRARY=/home/vostrikov/soft/atol-sdk-10.10.9.0/10.10.9.0/linux-x64/libfptr10.so
export ATOL_WORKER_EXECUTABLE=/home/vostrikov/soft/atol-sdk-10.10.9.0/axioma_atol_worker
dart run melos exec -c 1 --scope=axioma_fiscal -- \
  dart test test/integration/atol_native_test.dart test/integration/atol_process_test.dart
```

Эти tests используют version/create/destroy и не открывают устройство. Пустые
settings разрешены только для ABI handle; connect с ними запрещён. Product host
явно задаёт AtolDriverConfig: workerExecutable, libraryPath, deviceId, revision,
settings, expectedSerial, operatorName и printing mode. Серийный номер и ФФД 1.2
проверяются после connect. После crash/deadline session fenced;
восстановление — через host/device reconciliation, не автоматический resend.

Stock-JSON adapter поддерживает приход/возврат, коррекции с полным основанием
и явные shifts. Для целой маркированной единицы validateMarks должен подтвердить
все четыре ФФД 1.2 флага; результат привязан к точной операции, имеет срок
действия и используется один раз. Неполный ответ запрещает регистрацию.
Дробные маркированные позиции требуют отдельного проверенного профиля и
отклоняются до native submission. Mapping проверен по документации SDK и
fixtures; аппаратная приёмка ещё не выполнена. После потерянного ответа stock JSON не
доказывает business key/hash: query возвращает unknown, затем manual recovery.
Показатели shift opening/OFD/memory не выводятся из неполных status fields.

## 3. Установка runtime для будущего тестового стенда

Нужна только когда предстоит загружать native library/работать с тестовым устройством.
Использовать пакет из того же проверенного официального архива:

```bash
sudo apt install "$ATOL_DEB"
dpkg-query -W -f='${Package} ${Version} ${Architecture}\n' libfptr10
dpkg-query -L libfptr10
ldconfig -p | rg libfptr10
```

Имя `libfptr10` в последних трёх командах сначала сверяется с выводом
`dpkg-deb -f ... Package`. APT устанавливает зависимости, объявленные выбранным
пакетом; не добавлять случайные чужие репозитории или 32-битные библиотеки.
GUI, web server и службы не требуются для создания FFI bindings.
Права доступа к USB/serial настраиваются по документации именно установленного
релиза; приложение не должно постоянно запускаться от root.

## 4. Текущее состояние P7.4

Архив уже получен; header/library извлечены, версии/архитектура проверены,
bindings сгенерированы, worker собран и no-device smoke выполнен.
Владельцу сейчас не требуется устанавливать SDK в систему или запускать кассу.
Физическая приёмка требует отдельного разрешённого тестового стенда и donor receipt
AiResto M2.5. Установка пакета сама по себе не подтверждает работу оборудования.
