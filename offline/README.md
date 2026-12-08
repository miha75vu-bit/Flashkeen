# Flashkeen — установщик IPK (`flashkeen/offline`)

IPK — установщик оффлайн для Flashkeen с локальными пакетами. Скрипт берётся из `../online/flashkeen` при сборке.

## Офлайн-установка (для пользователя)

1. Положить `flashkeen_*.ipk` в **корень** USB или встроенной памяти.
2. В SSH вставить содержимое `../installers/install-ipk-offline.sh` (не `sh` с ПК).

## Сборка

```powershell
# из корня First
.\flashkeen\deploy-flashkeen-ipk.ps1 -Arch all
```

Или: `py -3 .\build.py --arch all` в этой папке.

После деплоя/бампа снимок версии: `../releases/<версия>/` (online-скрипт + все IPK).
