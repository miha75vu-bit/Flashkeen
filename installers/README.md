# Установщики Flashkeen

Все установщики и uninstall — только здесь (`flashkeen/installers/`). Дубликатов в корне репозитория нет.

| Файл | Режим | Что делает |
|---|---|---|
| `install.sh` | онлайн (скрипт) | Скачивает скрипт `flashkeen` с GitHub → `/opt/bin` |
| `uninstall.sh` | удаление | Удаляет Flashkeen (и опционально KeenSnap/KeenKit) |
| `install-ipk-online.sh` | онлайн IPK | Скачивает последний `flashkeen_*.ipk` с GitHub и ставит (`curl \| sh`) |
| `install-ipk-online-short.sh` | онлайн IPK | **То же самое**, что `install-ipk-online.sh`, но блок для вставки в SSH |
| `install-ipk-offline.sh` | офлайн IPK | Ищет `*flashkeen*.ipk` в корне дисков и ставит |
| `qui-manager.sh` | QUI для qBittorrent | Установка/обновление, удаление и установка русифицированной сборки |

`qui-manager.sh` встроен в меню qBittorrent Flashkeen. После первой установки qBittorrent предлагается установить QUI; позднее из меню qBittorrent можно установить, удалить или русифицировать QUI. Русская сборка загружается из проекта `miha75vu-bit/qui-ru-translation`, который автоматически собирает новые upstream-релизы.

## Связь online и short (IPK с GitHub)

Это **одна установка**, два способа запуска:

| | `install-ipk-online.sh` | `install-ipk-online-short.sh` |
|---|---|---|
| Как запускать | `curl …/install-ipk-online.sh \| sh` | вставить весь файл в SSH одним куском |
| Логика | скачать IPK → opkg install | та же |
| Когда | есть доступ к raw.githubusercontent.com | удобнее вставить текст, без отдельного curl на скрипт |

Не путать с `install.sh`: тот ставит **скрипт** Flashkeen, а не установщик оффлайн для Flashkeen.

Скачивание установщиков и IPK выполняется напрямую с GitHub, без DNS/hosts-исправлений, повторных попыток при ошибке соединения и прокси-зеркал. Для GitHub-запросов установлен тайм-аут соединения 10 секунд; при ошибке установщик предлагает добавить GitHub в список обхода прокси или маршрутизации.

## Скрипт онлайн

```sh
opkg update || true; opkg install curl || true
curl -fsSL https://raw.githubusercontent.com/miha75vu-bit/Flashkeen/main/flashkeen/installers/install.sh | sh
```

## Удаление

```sh
curl -fL -s "https://raw.githubusercontent.com/miha75vu-bit/Flashkeen/main/flashkeen/installers/uninstall.sh" -o /tmp/flashkeen-uninstall.sh && \
sh /tmp/flashkeen-uninstall.sh
```

## IPK онлайн (GitHub)

```sh
curl -fsSL https://raw.githubusercontent.com/miha75vu-bit/Flashkeen/main/flashkeen/installers/install-ipk-online.sh | sh
```

Или вставьте целиком `install-ipk-online-short.sh`.

## IPK офлайн (диск)

1. Положить `flashkeen_<ver>_<arch>.ipk` в **корень** USB или storage.
2. Вставить содержимое `install-ipk-offline.sh` в SSH.

Единственный канон блока — `install-ipk-offline.sh` (в `online/flashkeen` копии нет).
