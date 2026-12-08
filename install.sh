#!/bin/sh
# Онлайн-установка скрипта Flashkeen (не IPK): скачать flashkeen с GitHub в /opt/bin.
# Запуск: curl -fsSL .../flashkeen/installers/install.sh | sh
# Для IPK см. install-ipk-online.sh / install-ipk-offline.sh.
set -e

REPO="miha75vu-bit/Flashkeen"
# /releases/latest — только стабильный (не prerelease).
LATEST_ASSET_URL="https://github.com/$REPO/releases/latest/download/flashkeen"

OPKG_BIN="$(command -v opkg || true)"
if [ -z "$OPKG_BIN" ]; then
  echo "opkg не найден. Запустите установку в среде Entware."
  exit 1
fi

# Зависший /opt/tmp/opkg.lock (убитый SSH / прошлый opkg) — снять до любых opkg.
flashkeen_install_opkg_unlock() {
  _lock="/opt/tmp/opkg.lock"
  _pids=""
  if command -v pidof >/dev/null 2>&1; then
    _pids=$(pidof opkg 2>/dev/null || true)
  fi
  if [ -z "$_pids" ] && command -v fuser >/dev/null 2>&1 && [ -e "$_lock" ]; then
    _pids=$(fuser "$_lock" 2>/dev/null | tr -cs '0-9' ' ')
  fi
  if [ -z "$_pids" ] && [ -e "$_lock" ]; then
    for _fd in /proc/[0-9]*/fd/*; do
      [ -L "$_fd" ] || continue
      case "$(readlink "$_fd" 2>/dev/null)" in
        "$_lock"|*/opkg.lock) ;;
        *) continue ;;
      esac
      _p=$(printf '%s' "$_fd" | cut -d/ -f3)
      case "$_p" in ''|*[!0-9]*|$$) continue ;; esac
      _pids="$_pids $_p"
    done
  fi
  if [ -n "$_pids" ]; then
    echo "Обнаружена блокировка opkg — снимаю..."
    for _p in $_pids; do
      case "$_p" in ''|*[!0-9]*|$$) continue ;; esac
      kill "$_p" 2>/dev/null || true
    done
    sleep 1
    for _p in $_pids; do
      case "$_p" in ''|*[!0-9]*|$$) continue ;; esac
      kill -9 "$_p" 2>/dev/null || true
    done
  fi
  rm -f "$_lock" 2>/dev/null || true
}

# Вернуть native confs, если прошлый офлайн-сеанс оборвался (маски в /tmp).
for _fk_mask in /tmp/flashkeen.opkgfeeds.mask.* /tmp/flashkeen.opkgfeeds.mask.off.*; do
  [ -d "$_fk_mask" ] || continue
  if [ -f "$_fk_mask/opkg.conf" ]; then
    mv -f "$_fk_mask/opkg.conf" /opt/etc/opkg.conf 2>/dev/null || true
  fi
  for _fk_mf in "$_fk_mask"/*; do
    [ -f "$_fk_mf" ] || continue
    _fk_bn=$(basename "$_fk_mf")
    [ "$_fk_bn" = "opkg.conf" ] && continue
    case "$_fk_bn" in *.work.*) rm -f "$_fk_mf"; continue ;; esac
    mv -f "$_fk_mf" "/opt/etc/opkg/$_fk_bn" 2>/dev/null || true
  done
  rmdir "$_fk_mask" 2>/dev/null || rm -rf "$_fk_mask" 2>/dev/null || true
done

# Мёртвый file:// фид после IPK: BusyBox grep без -E его не вычищал.
for _fk_feed in /opt/etc/opkg/distfeeds.conf /opt/etc/opkg/customfeeds.conf /opt/etc/opkg.conf /opt/etc/opkg/*.conf; do
  [ -f "$_fk_feed" ] || continue
  case "$_fk_feed" in
    *flashkeen-full.conf|*flashkeen-offline.conf) rm -f "$_fk_feed"; continue ;;
  esac
  grep -qE 'flashkeen_full_all|flashkeen_offline_|file:///opt/share/flashkeen' "$_fk_feed" 2>/dev/null || continue
  _fk_tmp="${_fk_feed}.fkstrip.$$"
  grep -vE 'flashkeen_full_all|flashkeen_offline_|file:///opt/share/flashkeen' "$_fk_feed" > "$_fk_tmp" 2>/dev/null || : > "$_fk_tmp"
  if [ -s "$_fk_tmp" ]; then
    mv -f "$_fk_tmp" "$_fk_feed"
  else
    rm -f "$_fk_tmp"
    case "$_fk_feed" in
      /opt/etc/opkg.conf|*/opkg.conf) ;;
      *) : > "$_fk_feed" ;;
    esac
  fi
done
rm -f /opt/etc/opkg/flashkeen-full.conf /opt/etc/opkg/flashkeen-offline.conf \
      /opt/etc/opkg/00-flashkeen-full.conf /opt/etc/opkg/00-flashkeen-offline.conf 2>/dev/null || true
_fk_lists=$(awk '/^[[:space:]]*lists_dir[[:space:]]/ { print $NF; exit }' /opt/etc/opkg.conf 2>/dev/null)
[ -n "$_fk_lists" ] || _fk_lists=/opt/var/opkg-lists
rm -f "$_fk_lists/flashkeen_full_all" "$_fk_lists/flashkeen_offline_entware" "$_fk_lists/flashkeen_offline_feedly" 2>/dev/null || true

# Duplicate src: штатные фиды уже в customfeeds — удалить distfeeds (дефолтные пути).
_fk_df="/opt/etc/opkg/distfeeds.conf"
_fk_cf="/opt/etc/opkg/customfeeds.conf"
if [ -f "$_fk_df" ] && [ -f "$_fk_cf" ] \
  && grep -qE '^[[:space:]]*src/gz[[:space:]]+entware([[:space:]]|$)' "$_fk_cf" 2>/dev/null \
  && grep -qE '^[[:space:]]*src/gz[[:space:]]+keendev([[:space:]]|$)' "$_fk_cf" 2>/dev/null; then
  rm -f "$_fk_df" 2>/dev/null || true
fi

if ! command -v curl >/dev/null 2>&1; then
  flashkeen_install_opkg_unlock
  "$OPKG_BIN" update || true
  "$OPKG_BIN" install curl || {
    echo "Не удалось установить curl."
    exit 1
  }
fi

mkdir -p /opt/bin

flashkeen_download_ok() {
  [ -s /opt/bin/flashkeen ] || return 1
  case "$(head -n 1 /opt/bin/flashkeen 2>/dev/null)" in
    '#!/'*) return 0 ;;
  esac
  return 1
}

echo "Скачиваю последнюю стабильную версию Flashkeen с GitHub..."
_fk_tmp="/tmp/flashkeen.dl.$$"
rm -f "$_fk_tmp" 2>/dev/null || true
flashkeen_tmp_ok() {
  [ -s "$_fk_tmp" ] || return 1
  case "$(head -n 1 "$_fk_tmp" 2>/dev/null)" in
    '#!/'*) return 0 ;;
  esac
  return 1
}

if ! curl -fL --connect-timeout 10 --max-time 180 "$LATEST_ASSET_URL" -o "$_fk_tmp"; then
  rm -f "$_fk_tmp" 2>/dev/null || true
  echo "Не удалось подключиться к GitHub за 10 секунд."
  echo "Если доступ ограничен, добавьте GitHub в список обхода вашего прокси или маршрутизации."
  echo "Текущий /opt/bin/flashkeen не трогал."
  exit 1
fi
if ! flashkeen_tmp_ok; then
  rm -f "$_fk_tmp" 2>/dev/null || true
  echo "Скачанный файл не похож на Flashkeen."
  exit 1
fi
# CRLF с Windows/GitHub → «not found» у shebang на BusyBox.
_fk_lf="/tmp/flashkeen.dl.lf.$$"
if tr -d '\r' < "$_fk_tmp" > "$_fk_lf" 2>/dev/null; then
  mv -f "$_fk_lf" "$_fk_tmp" 2>/dev/null || rm -f "$_fk_lf"
else
  rm -f "$_fk_lf" 2>/dev/null || true
fi

mkdir -p /opt/bin
mv -f "$_fk_tmp" /opt/bin/flashkeen
if ! flashkeen_download_ok; then
  echo "Скачанный файл не похож на flashkeen."
  exit 1
fi

chmod +x /opt/bin/flashkeen

flashkeen_alias_is_managed() {
  _path="$1"
  _name="$2"
  if [ -L "$_path" ]; then
    case "$(readlink "$_path" 2>/dev/null)" in
      /opt/bin/flashkeen|flashkeen) return 0 ;;
      /opt/bin/flash|flash)
        case "$_name" in
          f|F)
            [ -f /opt/bin/flash ] && {
              grep -Fq '# flashkeen-managed-launcher' /opt/bin/flash 2>/dev/null \
                || grep -Fq 'exec "/opt/bin/flashkeen" "$@"' /opt/bin/flash 2>/dev/null \
                || grep -Fq 'exec /opt/bin/flashkeen "$@"' /opt/bin/flash 2>/dev/null
            } && return 0
            ;;
        esac
        return 1
        ;;
      *) return 1 ;;
    esac
  fi
  [ -f "$_path" ] || return 1
  grep -Fq '# flashkeen-managed-launcher' "$_path" 2>/dev/null \
    || grep -Fxq 'exec "/opt/bin/flashkeen" "$@"' "$_path" 2>/dev/null \
    || grep -Fxq 'exec /opt/bin/flashkeen "$@"' "$_path" 2>/dev/null
}

flashkeen_install_link_alias() {
  _name="$1"
  _path="/opt/bin/$_name"
  if [ -e "$_path" ] || [ -L "$_path" ]; then
    if ! flashkeen_alias_is_managed "$_path" "$_name"; then
      echo "Команда $_name уже занята другой программой ($_path); не перезаписываю."
      return 0
    fi
  fi
  ln -sf /opt/bin/flashkeen "$_path"
}

flashkeen_install_script_alias() {
  _name="$1"
  _path="/opt/bin/$_name"
  if [ -e "$_path" ] || [ -L "$_path" ]; then
    if ! flashkeen_alias_is_managed "$_path" "$_name"; then
      echo "Команда $_name уже занята другой программой ($_path); не перезаписываю."
      return 0
    fi
  fi
  _tmp="/opt/bin/.$_name.flashkeen.$$"
  printf '%s\n' '#!/bin/sh' '# flashkeen-managed-launcher' \
    'exec /opt/bin/flashkeen "$@"' > "$_tmp"
  chmod +x "$_tmp"
  mv -f "$_tmp" "$_path"
}

# Обновлять собственные ярлыки; не затирать команды других программ.
flashkeen_install_link_alias Flashkeen
flashkeen_install_link_alias flash
for _fn in f F; do
  flashkeen_install_script_alias "$_fn"
done

echo "Установка базовых пакетов Entware..."
flashkeen_install_opkg_unlock
# sh … — на случай, если shebang всё же битый.
sh /opt/bin/flashkeen --install-core-packages || true

echo "Flashkeen установлен."
_launch_line="Запуск: flashkeen  или  Flashkeen  или  flash"
for _fn in f F; do
  _fpath="/opt/bin/$_fn"
  if [ -L "$_fpath" ]; then
    case "$(readlink "$_fpath" 2>/dev/null)" in
      *flashkeen) _launch_line="$_launch_line  или  $_fn" ;;
    esac
  elif [ -f "$_fpath" ] && head -n 5 "$_fpath" 2>/dev/null | grep -q 'exec .*flashkeen'; then
    _launch_line="$_launch_line  или  $_fn"
  fi
done
echo "$_launch_line"
