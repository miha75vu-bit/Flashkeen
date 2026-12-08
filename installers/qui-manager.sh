#!/bin/sh

set -u

QUI_REPO="autobrr/qui"
QUI_API_URL="https://api.github.com/repos/$QUI_REPO/releases/latest"
QUI_RU_INSTALLER_URL="https://raw.githubusercontent.com/miha75vu-bit/qui-ru-translation/main/install-ru-entware.sh"
QUI_BIN="/opt/bin/qui"
QUI_CONFIG_DIR="/opt/etc/qui"
QUI_INIT="/opt/etc/init.d/S99qui"
QUI_PORT="7476"
QUI_WORK="/tmp/qui-manager.$$"

qui_error() {
    printf 'Ошибка: %s\n' "$*" >&2
}

qui_arch_suffix() {
    case "$(uname -m 2>/dev/null)" in
        aarch64|arm64) printf '%s\n' "arm64" ;;
        armv7*|armv6*) printf '%s\n' "arm" ;;
        x86_64|amd64) printf '%s\n' "x86_64" ;;
        *) return 1 ;;
    esac
}

qui_ensure_tools() {
    command -v opkg >/dev/null 2>&1 || {
        qui_error "Entware/opkg не найден."
        return 1
    }

    _qui_packages=""
    command -v curl >/dev/null 2>&1 || _qui_packages="$_qui_packages curl"
    command -v sha256sum >/dev/null 2>&1 || _qui_packages="$_qui_packages coreutils-sha256sum"
    command -v tar >/dev/null 2>&1 || _qui_packages="$_qui_packages tar"
    if [ -n "$_qui_packages" ]; then
        opkg update || {
            qui_error "Не удалось обновить список пакетов Entware."
            return 1
        }
        opkg install ca-bundle $_qui_packages || {
            qui_error "Не удалось установить необходимые утилиты:$_qui_packages"
            return 1
        }
    fi
}

qui_download_release() {
    _qui_arch=$(qui_arch_suffix) || {
        qui_error "QUI не публикует бинарник для архитектуры $(uname -m 2>/dev/null). Поддерживаются ARM64, ARMv7 и x86_64."
        return 1
    }
    mkdir -p "$QUI_WORK" || {
        qui_error "Не удалось создать временную папку."
        return 1
    }
    _qui_api="$QUI_WORK/release.json"
    if ! curl -fsSL --connect-timeout 10 --max-time 60 "$QUI_API_URL" -o "$_qui_api"; then
        qui_error "Не удалось получить релиз QUI с GitHub. Проверьте соединение и при необходимости добавьте GitHub в обход."
        return 1
    fi

    _qui_tag=$(awk -F '"' '/"tag_name"[[:space:]]*:/ { print $4; exit }' "$_qui_api")
    _qui_version=${_qui_tag#v}
    _qui_asset="qui_${_qui_version}_linux_${_qui_arch}.tar.gz"
    _qui_url=$(awk -v asset="$_qui_asset" '
        /"browser_download_url"[[:space:]]*:/ {
            line = $0
            if (index(line, asset)) {
                sub(/.*"browser_download_url"[[:space:]]*:[[:space:]]*"/, "", line)
                sub(/".*/, "", line)
                print line
                exit
            }
        }
    ' "$_qui_api")
    [ -n "$_qui_tag" ] && [ -n "$_qui_url" ] || {
        qui_error "В последнем релизе QUI не найден архив для linux_${_qui_arch}."
        return 1
    }

    _qui_archive="$QUI_WORK/$_qui_asset"
    _qui_checksums="$QUI_WORK/checksums.txt"
    if ! curl -fL --connect-timeout 10 --max-time 300 "$_qui_url" -o "$_qui_archive"; then
        qui_error "Не удалось скачать архив QUI."
        return 1
    fi
    if ! curl -fL --connect-timeout 10 --max-time 30 "${_qui_url%/*}/checksums.txt" -o "$_qui_checksums"; then
        qui_error "Не удалось скачать контрольные суммы QUI."
        return 1
    fi

    _qui_expected=$(awk -v asset="$_qui_asset" '$2 == asset || $2 == "*" asset { print $1; exit }' "$_qui_checksums")
    _qui_actual=$(sha256sum "$_qui_archive" | awk '{ print $1 }')
    [ -n "$_qui_expected" ] && [ "$_qui_expected" = "$_qui_actual" ] || {
        qui_error "Контрольная сумма архива QUI не совпала."
        return 1
    }

    mkdir -p "$QUI_WORK/unpacked" || return 1
    tar -xzf "$_qui_archive" -C "$QUI_WORK/unpacked" || {
        qui_error "Не удалось распаковать архив QUI."
        return 1
    }
    _qui_binary=$(find "$QUI_WORK/unpacked" -type f -name qui -print 2>/dev/null | sed -n '1p')
    [ -n "$_qui_binary" ] && [ -s "$_qui_binary" ] || {
        qui_error "В архиве QUI не найден бинарник qui."
        return 1
    }
    printf '%s\n' "$_qui_binary" > "$QUI_WORK/binary"
    printf '%s\n' "$_qui_tag" > "$QUI_WORK/version"
}

qui_install() {
    qui_ensure_tools || return 1
    qui_download_release || return 1

    _qui_new=$(cat "$QUI_WORK/binary")
    _qui_tag=$(cat "$QUI_WORK/version")
    _qui_tmp="${QUI_BIN}.new.$$"
    mkdir -p /opt/bin /opt/etc/init.d "$QUI_CONFIG_DIR" || {
        qui_error "Не удалось создать каталоги установки."
        return 1
    }
    if [ ! -f "$QUI_CONFIG_DIR/config.toml" ]; then
        cat > "$QUI_CONFIG_DIR/config.toml" <<EOF
host = "0.0.0.0"
port = $QUI_PORT
EOF
    fi

    if [ -f "$QUI_INIT" ]; then
        if ! grep -q 'PROCS=qui' "$QUI_INIT" || ! grep -q 'serve --config-dir /opt/etc/qui' "$QUI_INIT"; then
            qui_error "$QUI_INIT уже занят другим сервисом; файл не изменён."
            return 1
        fi
        "$QUI_INIT" stop || {
            qui_error "Не удалось остановить существующий сервис QUI."
            return 1
        }
    fi

    cp "$_qui_new" "$_qui_tmp" || {
        qui_error "Не удалось подготовить бинарник QUI."
        return 1
    }
    chmod 755 "$_qui_tmp" || return 1
    if [ -f "$QUI_BIN" ]; then
        _qui_backup="${QUI_BIN}.bak.$(date +%Y%m%d%H%M%S)"
        cp -p "$QUI_BIN" "$_qui_backup" || {
            qui_error "Не удалось сохранить резервную копию $QUI_BIN."
            return 1
        }
        echo "Резервная копия: $_qui_backup"
    fi
    mv -f "$_qui_tmp" "$QUI_BIN" || {
        qui_error "Не удалось установить бинарник QUI."
        return 1
    }

    if [ ! -f "$QUI_INIT" ]; then
        cat > "$QUI_INIT" <<'INIT'
#!/bin/sh
# flashkeen-managed-qui-init
ENABLED=yes
PROCS=qui
ARGS="serve --config-dir /opt/etc/qui"
PREARGS=""
DESC=$PROCS
PATH=/opt/sbin:/opt/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

. /opt/etc/init.d/rc.func
INIT
        chmod 755 "$QUI_INIT" || return 1
    fi

    if ! "$QUI_INIT" start; then
        if [ -n "${_qui_backup:-}" ] && [ -f "$_qui_backup" ]; then
            cp -p "$_qui_backup" "$QUI_BIN" || true
            "$QUI_INIT" start || true
        fi
        qui_error "Не удалось запустить QUI $_qui_tag."
        return 1
    fi

    _qui_ip=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{ for (i=1; i<=NF; i++) if ($i == "src") { print $(i+1); exit } }')
    [ -n "$_qui_ip" ] || _qui_ip="IP-вашего-роутера"
    echo "QUI $_qui_tag установлен и запущен."
    echo "Веб-интерфейс: http://${_qui_ip}:${QUI_PORT}"
    echo "Для доступа извне используйте VPN; не открывайте порт QUI в интернет."
}

qui_translate() {
    qui_ensure_tools || return 1
    mkdir -p "$QUI_WORK" || {
        qui_error "Не удалось создать временную папку."
        return 1
    }

    _qui_installer="$QUI_WORK/install-ru-entware.sh"
    if ! curl -fsSL --connect-timeout 10 --max-time 60 "$QUI_RU_INSTALLER_URL" -o "$_qui_installer"; then
        qui_error "Не удалось соединиться с GitHub за 10 секунд или загрузить установщик. При необходимости добавьте GitHub в обход."
        return 1
    fi
    sh "$_qui_installer"
}

qui_remove() {
    printf 'Удалить бинарник QUI и все настройки в /opt/etc/qui? [y/N]: '
    IFS= read -r _qui_answer < /dev/tty || return 1
    case "$_qui_answer" in
        y|Y|д|Д) ;;
        *) echo "Удаление отменено."; return 0 ;;
    esac

    if [ -f "$QUI_INIT" ]; then
        if grep -q 'PROCS=qui' "$QUI_INIT" && grep -q 'serve --config-dir /opt/etc/qui' "$QUI_INIT"; then
            "$QUI_INIT" stop || {
                qui_error "Не удалось остановить сервис QUI; файлы оставлены."
                return 1
            }
            rm -f "$QUI_INIT"
        else
            qui_error "$QUI_INIT не похож на сервис QUI; файл оставлен."
            return 1
        fi
    else
        killall qui >/dev/null 2>&1 || true
    fi

    rm -f "$QUI_BIN"
    rm -rf "$QUI_CONFIG_DIR" /opt/root/.config/qui /root/.config/qui
    echo "QUI и его настройки удалены."
}

qui_cleanup() {
    rm -rf "$QUI_WORK"
}
trap qui_cleanup EXIT HUP INT TERM

if [ "${1:-}" = "install" ]; then
    qui_install
    exit $?
fi

clear 2>/dev/null || true
echo "=== Управление веб-интерфейсом QUI для qBittorrent ==="
echo "QUI объединяет несколько qBittorrent в одном окне и показывает графики скорости."
echo "Доступ: ARM64, ARMv7 и x86_64. Установка/обновление сохраняет настройки."
echo "1) Установить или обновить QUI"
echo "2) Полностью удалить QUI и настройки"
echo "3) Установить русифицированную сборку QUI"
echo "0) Выход"
printf 'Выберите пункт [1-3, 0]: '
IFS= read -r QUI_CHOICE < /dev/tty || exit 0

case "$QUI_CHOICE" in
    1) qui_install ;;
    2) qui_remove ;;
    3) qui_translate ;;
    0) echo "Выход." ;;
    *) qui_error "Неверный выбор."; exit 1 ;;
esac
