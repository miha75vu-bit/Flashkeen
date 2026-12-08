# Сборка IPK Flashkeen. Рабочий каталог — эта папка.
$ErrorActionPreference = "Stop"
Set-Location -LiteralPath $PSScriptRoot
py -3 .\build.py @args
