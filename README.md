<p align="center">
  <img src="VaultMonitor/Resources/Assets.xcassets/AppIcon.appiconset/server-256.png" width="104" height="104" alt="">
</p>

<h1 align="center">VaultMonitor</h1>

<p align="center">
  <a href="#english">English</a> · <a href="#русский">Русский</a> ·
  <a href="https://github.com/alexprowars/VaultMonitor/releases">Releases / Релизы</a> ·
  <a href="docs/README.md">Guides / Документация</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/overview-dark.png">
  <img src="docs/screenshots/overview-light.png" width="100%" alt="Customizable VaultMonitor dashboard with CPU, memory, disk, network and GPU readings">
</picture>

## English

VaultMonitor is a native macOS app for monitoring and managing Debian and Ubuntu servers over SSH. It uses OpenSSH on your Mac. You can save multiple server profiles and work with one server at a time.

- **Investigate a spike.** Compare CPU, memory, disk I/O and network traffic. Find the busiest process, inspect a systemd service and follow its logs.
- **[Customize the dashboard](docs/overview/README.md#customize-the-dashboard).** Arrange 24 types of widgets in a shared layout or adjust the view for a specific server.
- **Manage Docker and KVM.** Check container health, validate Compose changes before deployment, open a VM console over VNC or schedule disk backups.
- **Publish and maintain websites.** Reuse [Nginx templates](docs/web-servers/README.md#nginx-templates), preview each site's configuration and check HTTP responses and certificate expiry.
- **Work with files.** Transfer folders over SFTP, preview files with Quick Look and review changes before saving to the server.

Live monitoring works over SSH. The optional [VaultMonitor Agent](docs/settings/README.md#install-the-optional-monitoring-agent) keeps collecting host and VM metrics while your Mac is disconnected. It stores 30 days of history by default.

### Quick start

You’ll need an Apple silicon Mac running **macOS Tahoe 26 or later** and SSH key access to the server. Commands run with your SSH account’s permissions. File transfers require SFTP. Features such as Compose editing and configuration history require Python 3 on the server.

1. Download the [DMG and checksum](https://github.com/alexprowars/VaultMonitor/releases/latest), then [verify and install the app](docs/servers/README.md#installation).
2. Press **⌘N** and enter a host address or an alias from `~/.ssh/config`. If you normally run `ssh vault`, enter `vault`.
3. Choose **Save and Connect** and verify the host key fingerprint before accepting it.

Press **⌘J** to open a terminal below the current section. On a server running Nginx, press **⌘K** and type `logs nginx` to jump to its journal.

| Area | Guides |
| --- | --- |
| Connection | [Servers and SSH keys](docs/servers/README.md) · [Settings](docs/settings/README.md) · [Terminal](docs/terminal/README.md) |
| Monitoring | [Overview](docs/overview/README.md) · [Hardware and Problem Center](docs/hardware/README.md) · [Processes](docs/processes/README.md) · [Services](docs/services/README.md) · [Logs](docs/logs/README.md) |
| Applications | [Docker](docs/docker/README.md) · [Virtual machines](docs/vm/README.md) · [Web Servers](docs/web-servers/README.md) · [Databases](docs/databases/README.md) |
| Data | [Files](docs/files/README.md) · [Storage](docs/storage/README.md) · [Samba](docs/samba/README.md) · [Change History](docs/history/README.md) |
| System | [Packages](docs/packages/README.md) · [Network](docs/network/README.md) · [Users](docs/users/README.md) · [Cron](docs/cron/README.md) · [Security](docs/security/README.md) |

[All illustrated guides](docs/README.md) · [Build and test](docs/build/README.md)

## Русский

VaultMonitor — приложение для macOS, которое помогает следить за состоянием серверов Debian и Ubuntu и управлять ими через OpenSSH на Mac. Можно сохранить несколько профилей и работать с одним сервером за раз.

- **Найти причину скачка нагрузки.** Сопоставьте загрузку CPU, расход памяти, активность дисков и сетевой трафик. Найдите самый загруженный процесс, проверьте службу systemd и откройте её журнал.
- **[Настроить обзор](docs/overview/README.ru.md#как-настроить-обзор).** Выберите виджеты из 24 доступных типов и сохраните раскладку для одного сервера или для всех профилей без индивидуальных настроек.
- **Управлять Docker и KVM.** Следите за состоянием контейнеров, проверяйте конфигурацию Compose перед развёртыванием, открывайте консоль VM по VNC и настраивайте резервное копирование дисков по расписанию.
- **Публиковать и обслуживать сайты.** Используйте [шаблоны Nginx](docs/web-servers/README.ru.md#шаблоны-nginx), просматривайте конфигурацию перед публикацией и проверяйте ответы HTTP и сроки действия сертификатов.
- **Работать с файлами.** Передавайте папки по SFTP, просматривайте файлы через Quick Look и проверяйте изменения перед сохранением на сервере.

Для текущих показателей достаточно SSH. Дополнительный [VaultMonitor Agent](docs/settings/README.ru.md#установка-vaultmonitor-agent) продолжает собирать метрики хоста и виртуальных машин, пока Mac отключён. По умолчанию агент хранит историю за 30 дней.

### Быстрый старт

Понадобятся Mac с Apple silicon, **macOS Tahoe 26 или новее** и доступ к серверу по SSH-ключу. Команды выполняются с правами пользователя SSH. Для передачи файлов нужен SFTP, а для редактирования Compose и истории конфигураций — Python 3 на сервере.

1. Скачайте [DMG и контрольную сумму](https://github.com/alexprowars/VaultMonitor/releases/latest), [проверьте файл и установите приложение](docs/servers/README.ru.md#установка).
2. Нажмите **⌘N** и введите адрес или псевдоним из `~/.ssh/config`. Если обычно подключаетесь командой `ssh vault`, введите `vault`.
3. Нажмите **Сохранить и подключить** и сверьте отпечаток ключа сервера перед подтверждением.

Нажмите **⌘J**, чтобы открыть терминал под текущим разделом. Если на сервере работает Nginx, нажмите **⌘K** и введите `logs nginx` для перехода к журналу службы.

| Задача | Руководства |
| --- | --- |
| Подключение | [Серверы и SSH-ключи](docs/servers/README.ru.md) · [Настройки](docs/settings/README.ru.md) · [Терминал](docs/terminal/README.ru.md) |
| Мониторинг | [Обзор](docs/overview/README.ru.md) · [Оборудование и Центр проблем](docs/hardware/README.ru.md) · [Процессы](docs/processes/README.ru.md) · [Службы](docs/services/README.ru.md) · [Журналы](docs/logs/README.ru.md) |
| Приложения | [Docker](docs/docker/README.ru.md) · [Виртуальные машины](docs/vm/README.ru.md) · [Веб-серверы](docs/web-servers/README.ru.md) · [Базы данных](docs/databases/README.ru.md) |
| Данные | [Файлы](docs/files/README.ru.md) · [Хранилище](docs/storage/README.ru.md) · [Samba](docs/samba/README.ru.md) · [История изменений](docs/history/README.ru.md) |
| Система | [Пакеты](docs/packages/README.ru.md) · [Сеть](docs/network/README.ru.md) · [Пользователи](docs/users/README.ru.md) · [Cron](docs/cron/README.ru.md) · [Безопасность](docs/security/README.ru.md) |

[Все инструкции со скриншотами](docs/README.md) · [Сборка и тестирование](docs/build/README.ru.md)
