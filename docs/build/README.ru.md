[VaultMonitor](../../README.md#русский) · [Все разделы](../README.md) · [English](README.md)

# Сборка и тестирование

Для разработки нужны Mac с Apple silicon и macOS Tahoe 26.0 или новее, Xcode 26+, Go 1.26+ и Python 3. Xcode вызывает [Agent/build.py](../../Agent/build.py) для кросс-компиляции двух сборок агента Linux и упаковки лицензий. При первой сборке скачиваются зафиксированные модули Go. На сервере Go не нужен.

1. Откройте [VaultMonitor.xcodeproj](../../VaultMonitor.xcodeproj) в Xcode. Дождитесь загрузки [зависимостей Swift Package Manager](../../VaultMonitor.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved).
2. Выберите схему **VaultMonitor** и устройство **My Mac**.
3. Нажмите **⌘R**. При запросе на `SwiftTermBuildInfoPlugin` проверьте плагин [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) и разрешите его для сборки.

## Локальная сборка Release

В корне репозитория выполните `make app` или запустите Xcode напрямую.

```sh
xcodebuild -project VaultMonitor.xcodeproj -scheme VaultMonitor \
  -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath .build/Xcode build
```

Готовое приложение находится в `.build/Xcode/Build/Products/Release/VaultMonitor.app`. Сборка DMG добавляет Sparkle для обновлений. Подпись и выпуск описаны в [руководстве по упаковке](../../Scripts/Release/README.md).

Xcode включает локальный [noVNC](https://github.com/novnc/noVNC/tree/v1.7.0) и [лицензии](../../VaultMonitor/Resources/Licenses/noVNC-LICENSE.txt). После изменения [моста WebKit](../../Scripts/VNC/viewer.js) или закреплённых npm-зависимостей пересоберите клиент командой `bash Scripts/VNC/build.sh`. Для этого нужны Node.js и npm. Для обычной сборки и работы VNC на сервере Node.js не нужен.

## Проверки

Запускайте команды из корня репозитория.

| Команда | Что проверяет |
| --- | --- |
| `make test` или **⌘U** в Xcode | Фоновые тесты macOS. VaultMonitor не открывает главное окно и не перехватывает фокус |
| `make test-ui` | Полный набор тестов macOS, включая проверки главного окна, системных меню и окон VNC. Эти проверки могут переключать фокус |
| `(cd Agent && go test ./... && go vet ./...)` | Сборщик метрик и SQLite |
| `python3 -I Integration/SiteReportTests.py` | Отчёты и выборочное резервное копирование сайтов |
| `python3 -I Integration/HardwareTests.py` | Сведения об оборудовании и датчики Linux на тестовых данных |
| `python3 -I Integration/WorkerTests.py` | Проверки серверных сценариев и дампов |

### Интеграционные тесты

Для этих проверок запустите Docker. Сценарии создают временные тестовые окружения.

- `bash Integration/agent.sh amd64` и `bash Integration/agent.sh arm64` загружают Debian 13 с systemd в QEMU без сетевого адаптера и доступа к папкам хоста. Проверяются установка, сбор метрик, sudo, обновления, откат, остановка и оба варианта удаления.
- `bash Integration/projects.sh` запускает Nginx, PHP-FPM, MariaDB и PostgreSQL во временном Debian с локальным сертификатом без публикации портов. Перед командой можно задать `VM_TEST_LARAVEL=1` для установки Laravel через Composer и проверок SQLite, MariaDB и PostgreSQL, `VM_TEST_WORDPRESS=1` для проверки WP-CLI и установки WordPress или `VM_TEST_RUNTIME=1` для проверки юнитов через `systemd-analyze`, Node.js за Nginx и управления процессами, логов и отката Supervisor. Эти тесты идут без загрузки systemd.
- `bash Integration/guest-agent.sh` проверяет службу внутри изолированной Debian VM с systemd, VirtIO Serial и локальным репозиторием. Проверяются UUID, установка через sudo, диагностика, остановка, запуск, перезапуск и удаление.
- `bash Integration/usb.sh` запускает временный гипервизор Debian с вложенной VM libvirt, двумя одинаковыми виртуальными USB-планшетами и диском QEMU. Физические устройства и каталоги хоста не подключаются. Для виртуального IOMMU, GPU, звука, Ethernet и VFIO используйте `VM_TEST_PCI=1 bash Integration/usb.sh`. Проверяются адреса QEMU и возврат сетевого интерфейса драйверу хоста.
- `bash Integration/vm.sh` проверяет обнаружение пакетов, тестовый драйвер libvirt, каталог и загрузку ISO без интернета, шаблоны, уплотнение и сжатие дисков, загрузку после конвертации, VGA и VirtIO-GPU, общие папки, проверку каталогов и ограничения снимков. Тесты используют эмуляцию CPU в Docker без подключения томов, публикации портов и доступа к гипервизору хоста.
- `VM_TEST_TRIM=1 bash Integration/vm.sh` дополнительно проверяет обмен файлами, режим чтения, размонтирование и освобождение места внутри Debian с ext4 и QEMU Guest Agent. Тест меняет разрешение через VNC, выбирает режим в госте с помощью `modetest` и проверяет размер кадра QEMU.

## Архитектура

Приложение использует Swift 6, SwiftUI и MVVM. В [каталоге каждого раздела](../../VaultMonitor/Features) находятся представления, модели представлений и команды сервера. [SessionModels](../../VaultMonitor/App/SessionModels.swift) хранит состояние текущего подключения. [SSHRequests](../../VaultMonitor/Core/SSH/SSHRequests.swift) ограничивает параллелизм, объединяет одинаковые чтения и отменяет запрос после отключения последнего подписчика.

## См. также

[Серверы и SSH-ключи](../servers/README.ru.md) · [Обзор](../overview/README.ru.md) · [Виртуальные машины](../vm/README.ru.md)
