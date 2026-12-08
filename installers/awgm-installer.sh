#!/bin/sh
# ==============================================================================
# Интерактивный установщик AmneziaWG Manager (AWGM)
# Канон: flashkeen/installers/awgm-installer.sh (встроен в online/flashkeen)
# ==============================================================================
# Скачивание, установка, обновление и откат пакетов AWGM на Entware (Keenetic).
# Источник релизов: GitHub.
# ==============================================================================

green="\033[92m"
red="\033[91m"
yellow="\033[93m"
light_blue="\033[96m"
reset="\033[0m"

REPO="hoaxisr/awg-manager"
API_URL="https://api.github.com/repos/$REPO/releases"
WORK_DIR="/opt/tmp"

awgm_read() {
    # $1 — prompt; результат в REPLY
    printf '%s' "$1"
    if [ -c /dev/tty ] 2>/dev/null; then
        IFS= read -r REPLY < /dev/tty
    else
        IFS= read -r REPLY
    fi
    REPLY=$(printf '%s' "$REPLY" | tr -d '\r')
}

clear 2>/dev/null || printf '\033c'
printf '%b\n' "${light_blue}================================================${reset}"
printf '%b\n' "${light_blue}   Интерактивный установщик AmneziaWG Manager   ${reset}"
printf '%b\n' "${light_blue}================================================${reset}"
printf '\n'

download_file() {
    _url="$1"
    _output="$2"

    printf '%b\n' "Скачивание файла: ${yellow}${_output}${reset}"
    printf '\n'

    if curl -fLo "$_output" --connect-timeout 10 "$_url"; then
        printf '%b\n' "  ${green}✓ Успешно скачано${reset}"
        return 0
    fi

    printf '\n%b\n' "${red}✗ Не удалось подключиться к GitHub за 10 секунд.${reset}"
    printf '%s\n' "Добавьте GitHub в список обхода вашего прокси или маршрутизации."
    return 1
}

printf '%b\n' "Получение списка версий из ${yellow}${REPO}${reset}..."

releases_json=$(curl -s --connect-timeout 10 --max-time 10 "$API_URL")

if [ -z "$releases_json" ]; then
    printf '%b\n' "${red}Не удалось подключиться к GitHub за 10 секунд.${reset}"
    printf '%s\n' "Добавьте GitHub в список обхода вашего прокси или маршрутизации."
    exit 1
fi

tags=$(echo "$releases_json" | grep -o '"tag_name": *"[^"]*"' | sed 's/"tag_name": "//; s/"//')

printf '\n%b\n' "${light_blue}Доступные версии:${reset}"
i=1
for t in $tags; do
    if [ "$t" = "latest" ]; then
        dev_file=$(echo "$releases_json" | grep -o '"browser_download_url": *"[^"]*"' | grep "/download/latest/awg-manager_" | head -n 1)
        if [ -n "$dev_file" ]; then
            dev_ver=$(echo "$dev_file" | sed 's/.*awg-manager_//; s/_[a-zA-Z0-9.-]*\.ipk.*//; s/%2B/+/g')
            printf '%b\n' "  $i) latest ${green}(Development build: $dev_ver)${reset}"
        else
            printf '%b\n' "  $i) latest ${green}(Development build)${reset}"
        fi
    else
        printf '%s\n' "  $i) $t"
    fi
    eval "tag_$i=\"$t\""
    i=$((i + 1))
done

printf '\n'
awgm_read "Выберите номер версии (x/ч для выхода) [по умолчанию 1]: "
ver_choice="$REPLY"
[ -z "$ver_choice" ] && ver_choice=1

if [ "$ver_choice" = "x" ] || [ "$ver_choice" = "X" ] || [ "$ver_choice" = "ч" ] || [ "$ver_choice" = "Ч" ]; then
    printf '\n%b\n' "${yellow}Скрипт прерван пользователем.${reset}"
    exit 0
fi

eval "selected_tag=\$tag_$ver_choice"
[ -z "$selected_tag" ] && { printf '%b\n' "${red}Ошибка выбора.${reset}"; exit 1; }

printf '%b\n' "Выбран тег: ${green}${selected_tag}${reset}"
printf '\n'

printf '%b\n' "${light_blue}Выберите архитектуру процессора:${reset}"
echo "  1) aarch64-3.10-kn (ARM64: KN-1011, KN-1811, KN-1910, KN-2710...)"
echo "  2) mips-3.4-kn     (MIPS: KN-1010, KN-1810, KN-1912...)"
echo "  3) mipsel-3.4-kn   (MIPSEL: KN-1111, KN-1211, KN-1611, KN-1711...)"
echo "  4) Ввести архитектуру вручную"
printf '\n'
awgm_read "Ваш выбор (x/ч для выхода) [по умолчанию 1]: "
arch_choice="$REPLY"
[ -z "$arch_choice" ] && arch_choice=1

if [ "$arch_choice" = "x" ] || [ "$arch_choice" = "X" ] || [ "$arch_choice" = "ч" ] || [ "$arch_choice" = "Ч" ]; then
    printf '\n%b\n' "${yellow}Скрипт прерван пользователем.${reset}"
    exit 0
fi

case "$arch_choice" in
    1) arch="aarch64-3.10-kn" ;;
    2) arch="mips-3.4-kn" ;;
    3) arch="mipsel-3.4-kn" ;;
    4)
        awgm_read "Введите суффикс (например: aarch64-3.10-kn): "
        arch="$REPLY"
        ;;
    *) printf '%b\n' "${red}Неверный выбор.${reset}"; exit 1 ;;
esac

printf '%b\n' "Выбрана архитектура: ${green}${arch}${reset}"
printf '\n'

download_url=$(echo "$releases_json" | grep -o '"browser_download_url": *"[^"]*"' | grep "/download/$selected_tag/" | grep "_${arch}\.ipk" | head -n 1 | sed 's/"browser_download_url": "//; s/"//')

if [ -z "$download_url" ]; then
    printf '%b\n' "${red}Ошибка: Файл для архитектуры ${arch} в релизе ${selected_tag} не найден!${reset}"
    exit 1
fi

file_name=$(basename "$download_url" | sed 's/%2B/+/g')

mkdir -p "$WORK_DIR"
cd "$WORK_DIR" || { printf '%b\n' "${red}Ошибка: Не удалось получить доступ к директории ${WORK_DIR}${reset}"; exit 1; }

if ! download_file "$download_url" "$file_name"; then
    exit 1
fi

if [ -f "$file_name" ]; then
    downloaded_ver=$(echo "$file_name" | sed 's/awg-manager_//; s/_[^_]*\.ipk//')
    installed_ver=$(opkg status awg-manager 2>/dev/null | grep -e '^Version:' | awk '{print $2}')

    if [ -z "$installed_ver" ]; then
        inst_msg="${yellow}не установлен${reset}"
        action_msg="Установить пакет"
        opkg_cmd="opkg install"
    elif [ "$installed_ver" = "$downloaded_ver" ]; then
        inst_msg="${green}${installed_ver}${reset}"
        action_msg="Переустановить эту же версию (--force-reinstall)"
        opkg_cmd="opkg install --force-reinstall"
    else
        inst_msg="${green}${installed_ver}${reset}"
        if opkg compare-versions "$installed_ver" "<" "$downloaded_ver" 2>/dev/null; then
            action_msg="Обновить версию"
            opkg_cmd="opkg install"
        elif opkg compare-versions "$installed_ver" ">" "$downloaded_ver" 2>/dev/null; then
            action_msg="Откатить на старую версию (--force-downgrade)"
            opkg_cmd="opkg install --force-downgrade"
        else
            action_msg="Установить другую версию (--force-reinstall --force-downgrade)"
            opkg_cmd="opkg install --force-reinstall --force-downgrade"
        fi
    fi

    printf '\n'
    printf '%b\n' "${light_blue}Текущая ситуация:${reset}"
    printf '%b\n' "  Установлено в системе: $inst_msg"
    printf '%b\n' "  Скачанный пакет:       ${green}${downloaded_ver}${reset}"
    printf '\n'
    echo "Что вы хотите сделать?"
    echo "  1) Оставить как есть (только сохранить архив)"
    printf '%b\n' "  2) ${green}${action_msg}${reset}"
    echo "  3) Распаковать архив"
    awgm_read "Ваш выбор (x/ч для выхода) [1]: "
    action_choice="$REPLY"

    [ -z "$action_choice" ] && action_choice=1

    case "$action_choice" in
        x|X|ч|Ч)
            printf '\n%b\n' "${yellow}Скрипт прерван пользователем. Файл сохранен в ${WORK_DIR}/${file_name}.${reset}"
            exit 0
            ;;
        2)
            if echo "$opkg_cmd" | grep -q "force"; then
                printf '\n%b\n' "${red}ВНИМАНИЕ: Перед переустановкой или откатом версии необходимо сделать бэкап настроек AWGM!${reset}"
                awgm_read "Продолжить установку? (y/n) [y]: "
                confirm_install="$REPLY"
                [ -z "$confirm_install" ] && confirm_install="y"
                case "$confirm_install" in
                    n|N|н|Н|x|X|ч|Ч)
                        printf '\n%b\n' "${yellow}Установка отменена. Файл сохранен в ${WORK_DIR}/${file_name}.${reset}"
                        exit 0
                        ;;
                esac
            fi

            printf '\n%b\n' "Запуск установки: ${yellow}${opkg_cmd} ${file_name}${reset}"
            # shellcheck disable=SC2086
            $opkg_cmd "$file_name"
            echo
            echo "Usage: /opt/etc/init.d/S99awg-manager {start|stop|restart|status}"
            ;;
        3)
            printf '\n%b\n' "Распаковка ${yellow}${file_name}${reset} в директорию ${WORK_DIR}..."
            dir_name="${file_name%.ipk}_extracted"
            mkdir -p "$dir_name"
            if tar -xzf "$file_name" -C "$dir_name" 2>/dev/null; then
                printf '%b\n' "${green}Архив распакован в папку ${WORK_DIR}/${dir_name}/${reset}"
            elif ar x "$file_name" --output "$dir_name" 2>/dev/null; then
                printf '%b\n' "${green}Архив распакован (через ar) в папку ${WORK_DIR}/${dir_name}/${reset}"
            else
                printf '%b\n' "${red}Не удалось распаковать архив.${reset}"
            fi
            ;;
        *)
            printf '\n%b\n' "${green}Файл сохранен в ${WORK_DIR}/${file_name}.${reset}"
            ;;
    esac
fi

printf '\n%b\n' "${green}Готово!${reset}"
