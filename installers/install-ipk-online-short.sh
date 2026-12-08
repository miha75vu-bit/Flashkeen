# Онлайн-установка офлайн-IPK с GitHub — вставьте ВЕСЬ блок ниже в SSH одним разом.
# То же, что install-ipk-online.sh, но для вставки в консоль (не curl|sh).
# Не копируйте построчно и не запускайте функции отдельно.

sh <<'FLASHKEEN_INSTALL_IPK'
set -e
REPO=miha75vu-bit/Flashkeen
_fk_opkg_unlock() {
  _lock=/opt/tmp/opkg.lock
  _pids=
  command -v pidof >/dev/null 2>&1 && _pids=$(pidof opkg 2>/dev/null || true)
  if [ -z "$_pids" ] && command -v fuser >/dev/null 2>&1 && [ -e "$_lock" ]; then
    _pids=$(fuser "$_lock" 2>/dev/null | tr -cs '0-9' ' ')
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
_fk_opkg_unlock
arch=$(opkg print-architecture 2>/dev/null | grep -oE 'mips-3|mipsel-3|aarch64-3' | head -n 1)
case "$arch" in
  mips-3) ca=mips-3.4 ;;
  mipsel-3) ca=mipsel-3.4 ;;
  aarch64-3) ca=aarch64-3.10 ;;
  *) echo "Не удалось определить архитектуру Entware."; exit 1 ;;
esac
_fk_curl_was_missing=0
_fk_pkgs_before="/tmp/flashkeen.ipk.pkgs.before.$$"
_fk_pkgs_after="/tmp/flashkeen.ipk.pkgs.after.$$"
if ! command -v curl >/dev/null 2>&1; then
  _fk_curl_was_missing=1
  opkg list-installed 2>/dev/null | awk '{print $1}' | sort > "$_fk_pkgs_before" || : > "$_fk_pkgs_before"
  _fk_opkg_unlock
  opkg install curl || { opkg update 2>/dev/null || true; opkg install curl || exit 1; }
fi
json=$(curl -fsSL --connect-timeout 10 --max-time 10 "https://api.github.com/repos/$REPO/releases/latest") || {
  echo "Не удалось подключиться к GitHub за 10 секунд."
  echo "Добавьте GitHub в список обхода вашего прокси или маршрутизации."
  exit 1
}
tag=$(printf '%s' "$json" | sed -n 's/.*"tag_name": "\([^"]*\)".*/\1/p' | head -n 1)
ver=$(printf '%s' "$tag" | sed 's/^[Ff]lashkeen//;s/^v//')
[ -n "$ver" ] || { echo "Не удалось прочитать версию релиза."; exit 1; }
f="flashkeen_${ver}_${ca}.ipk"
tmp="/tmp/$f"
url="https://github.com/$REPO/releases/download/${tag}/$f"
echo "IPK с GitHub: $f"
if [ ! -s "$tmp" ]; then
  curl -fL --connect-timeout 10 -o "$tmp" "$url" || {
    echo "Не удалось подключиться к GitHub за 10 секунд."
    echo "Добавьте GitHub в список обхода вашего прокси или маршрутизации."
    exit 1
  }
fi
# Не использовать битый кэш после неудачной установки.
if [ -s "$tmp" ]; then
  if command -v gzip >/dev/null 2>&1 && ! gzip -t "$tmp" 2>/dev/null; then
    rm -f "$tmp"
    curl -fL --connect-timeout 10 -o "$tmp" "$url" || {
      echo "Не удалось подключиться к GitHub за 10 секунд."
      echo "Добавьте GitHub в список обхода вашего прокси или маршрутизации."
      exit 1
    }
  fi
fi
if command -v gzip >/dev/null 2>&1 && gzip -t "$tmp" 2>/dev/null; then
  :
else
  m=$(od -An -tx1 -N 2 "$tmp" 2>/dev/null | tr -d ' \n')
  case "$m" in
    1f8b) ;;
    *) echo "Файл не похож на IPK Entware (ожидался gzip)."; exit 1 ;;
  esac
fi
# Для чистоты тестов: убрать curl и зависимости, которые ставили только ради скачивания IPK.
if [ "$_fk_curl_was_missing" = 1 ]; then
  opkg list-installed 2>/dev/null | awk '{print $1}' | sort > "$_fk_pkgs_after" || : > "$_fk_pkgs_after"
  if command -v comm >/dev/null 2>&1; then
    for _p in $(comm -13 "$_fk_pkgs_before" "$_fk_pkgs_after" 2>/dev/null); do
      [ -n "$_p" ] || continue
      opkg remove --autoremove "$_p" >/dev/null 2>&1 || opkg remove "$_p" >/dev/null 2>&1 || true
    done
  else
    opkg remove --autoremove curl >/dev/null 2>&1 || opkg remove curl >/dev/null 2>&1 || true
  fi
  rm -f "$_fk_pkgs_before" "$_fk_pkgs_after" 2>/dev/null || true
fi
export FLASHKEEN_INSTALLED_IPK_PATH="$tmp"
_fk_opkg_unlock
opkg remove flashkeen-installer >/dev/null 2>&1 || true
opkg list-installed 2>/dev/null | grep -q '^flashkeen ' && opkg remove flashkeen >/dev/null 2>&1 || true
# «Установка установщика…» пока opkg; «Распаковка…» — из preinst.
_fk_opkg_log="/tmp/flashkeen.ipk.opkg.$$"
_fk_opkg_rc="/tmp/flashkeen.ipk.opkg.rc.$$"
rm -f "$_fk_opkg_rc"
(
  if opkg install "$tmp" >"$_fk_opkg_log" 2>&1; then echo 0 >"$_fk_opkg_rc"
  elif opkg install --force-reinstall "$tmp" >"$_fk_opkg_log" 2>&1; then echo 0 >"$_fk_opkg_rc"
  else echo 1 >"$_fk_opkg_rc"; fi
) &
_opid=$!
_n=0
while kill -0 "$_opid" 2>/dev/null; do
  _bp=$(sed -n '1p' /opt/var/lib/flashkeen/ipk_install_blink.pid 2>/dev/null | tr -d '\r')
  case "$_bp" in ''|*[!0-9]*) ;; *)
    if kill -0 "$_bp" 2>/dev/null; then wait "$_opid" 2>/dev/null || true; break; fi ;;
  esac
  _n=$((_n + 1))
  case $((_n % 3)) in 1) _d='.' ;; 2) _d='..' ;; *) _d='...' ;; esac
  if [ -w /dev/tty ] 2>/dev/null; then printf '\r\033[KУстановка установщика%s' "$_d" >/dev/tty
  else printf '\r\033[KУстановка установщика%s' "$_d"; fi
  sleep 1
done
wait "$_opid" 2>/dev/null || true
_rc=$(sed -n '1p' "$_fk_opkg_rc" 2>/dev/null | tr -d '\r')
rm -f "$_fk_opkg_rc"
if [ "$_rc" != "0" ]; then
  if [ -w /dev/tty ] 2>/dev/null; then printf '\r\033[K\n' >/dev/tty; else printf '\r\033[K\n'; fi
  cat "$_fk_opkg_log" 2>/dev/null || true
  rm -f "$_fk_opkg_log"
  exit 1
fi
rm -f "$_fk_opkg_log"
[ -x /opt/bin/flashkeen ] && /opt/bin/flashkeen --write-flash-wrapper 2>/dev/null || true
echo "Готово."
exec /opt/bin/flash 2>/dev/null || exec /opt/bin/flashkeen
FLASHKEEN_INSTALL_IPK
