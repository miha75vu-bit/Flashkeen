#!/usr/bin/env python3
"""Сборка IPK-установщика Flashkeen для релизных версий."""

from __future__ import annotations

import argparse
import hashlib
import gzip
import io
import json
import os
import re
import shutil
import sys
import tarfile
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent
FLASHKEEN_SRC = ROOT.parent / "online" / "flashkeen"
INSTALLERS = ROOT.parent / "installers"
CACHE = ROOT / "cache"
DIST = ROOT / "dist"
SKIP_DEPS = {
    "libc",
    "libssp",
    "librt",
    "libpthread",
    "kernel",
    "busybox",
}

SEED_PACKAGES = [
    "curl",
    "libuuid",
    "libblkid",
    "libcomerr",
    "libss",
    "libe2p",
    "libext2fs",
    "libparted",
    "libfuse",
    "libreadline",
    "libncurses",
    "ntfs-3g",
    "parted",
    "tune2fs",
    "e2fsprogs",
    "resize2fs",
    "ntfs-3g-utils",
    "psmisc",
    "tar",
    "libacl",
    "findutils",
    "jq",
    "ca-certificates",
    "wget-ssl",
    "iptables",
    "ipset",
    "coreutils-nohup",
    "upx",
    "keensnap",
]

ARCHES = {
    "aarch64": {
        "entware": "https://bin.entware.net/aarch64-k3.10",
        "feedly": "https://spatiumstas.github.io/feedly/aarch64-3.10",
        "control_arch": "aarch64-3.10",
        "b4_arch": "arm64",
    },
    "mipsel": {
        "entware": "https://bin.entware.net/mipselsf-k3.4",
        "feedly": "https://spatiumstas.github.io/feedly/mipsel-3.4",
        "control_arch": "mipsel-3.4",
        "b4_arch": "mipsle_softfloat",
    },
    "mips": {
        "entware": "https://bin.entware.net/mipssf-k3.4",
        "feedly": "https://spatiumstas.github.io/feedly/mips-3.4",
        "control_arch": "mips-3.4",
        "b4_arch": "mips_softfloat",
    },
}

KEENKIT_URL = "https://raw.githubusercontent.com/spatiumstas/KeenKit/main/keenkit.sh"
B4_RELEASE_API = "https://api.github.com/repos/DanielLavrushin/b4/releases/latest"
B4_INSTALLER_URL = "https://raw.githubusercontent.com/DanielLavrushin/b4/main/install.sh"
UA = "Flashkeen-IPK-builder/1.0"


def read_flashkeen_version(src: Path) -> str:
    text = src.read_text(encoding="utf-8")
    m = re.search(r'^FLASHKEEN_VERSION="([^"]+)"', text, re.M)
    if not m:
        raise SystemExit(f"Не найден FLASHKEEN_VERSION в {src}")
    return m.group(1).strip()


def http_get(url: str, timeout: float = 60) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.read()
    except urllib.error.HTTPError as exc:
        raise SystemExit(f"HTTP {exc.code}: {url}") from exc
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        raise SystemExit(f"Сеть: {url}: {exc}") from exc


def parse_packages_index(raw: str, base_url: str) -> dict[str, dict[str, str]]:
    pkgs: dict[str, dict[str, str]] = {}
    cur: dict[str, str] = {}
    for line in raw.splitlines():
        if not line.strip():
            name = cur.get("Package")
            if name:
                cur["base_url"] = base_url
                pkgs[name] = cur
            cur = {}
            continue
        if ":" in line:
            key, val = line.split(":", 1)
            cur[key.strip()] = val.strip()
    name = cur.get("Package")
    if name:
        cur["base_url"] = base_url
        pkgs[name] = cur
    return pkgs


def dep_names(depends: str) -> list[str]:
    names: list[str] = []
    if not depends:
        return names
    for part in depends.split(","):
        token = part.strip()
        if not token:
            continue
        name = token.split()[0].split("(")[0].strip()
        if name and name not in SKIP_DEPS:
            names.append(name)
    return names


def load_index(arch_key: str) -> dict[str, dict[str, str]]:
    cfg = ARCHES[arch_key]
    merged: dict[str, dict[str, str]] = {}
    primary = cfg["entware"]
    ent_gz = http_get(primary + "/Packages.gz", timeout=10)
    print(f"  Packages.gz Entware: {primary}")
    ent_txt = gzip.decompress(ent_gz).decode("utf-8", "replace")
    merged.update(parse_packages_index(ent_txt, primary))
    feedly_txt = http_get(cfg["feedly"] + "/Packages").decode("utf-8", "replace")
    for name, meta in parse_packages_index(feedly_txt, cfg["feedly"]).items():
        merged[name] = meta
    return merged


def resolve_closure(index: dict[str, dict[str, str]], seeds: list[str]) -> list[str]:
    wanted: list[str] = []
    seen: set[str] = set()

    def add(name: str) -> None:
        if name in seen or name in SKIP_DEPS:
            return
        if name not in index:
            print(f"  предупреждение: пакета {name} нет в индексе, пропускаю")
            return
        seen.add(name)
        for dep in dep_names(index[name].get("Depends", "")):
            add(dep)
        wanted.append(name)

    for seed in seeds:
        add(seed)
    return wanted


def download_ipk(meta: dict[str, str], dest_dir: Path) -> Path:
    filename = meta["Filename"]
    url = meta["base_url"].rstrip("/") + "/" + filename
    dest = dest_dir / filename
    if dest.exists() and dest.stat().st_size > 0:
        return dest
    print(f"  качаю {filename}")
    dest.write_bytes(http_get(url))
    return dest


def subset_packages_text(index: dict[str, dict[str, str]], names: list[str]) -> str:
    blocks: list[str] = []
    for name in names:
        meta = index[name]
        lines = []
        for key in (
            "Package",
            "Version",
            "Depends",
            "Provides",
            "Conflicts",
            "Section",
            "Architecture",
            "Filename",
            "Size",
            "SHA256sum",
            "MD5Sum",
            "Description",
        ):
            if key in meta:
                lines.append(f"{key}: {meta[key]}")
        blocks.append("\n".join(lines) + "\n")
    return "\n".join(blocks)


def tar_add_bytes(tar: tarfile.TarFile, arcname: str, data: bytes, mode: int = 0o644) -> None:
    info = tarfile.TarInfo(name=arcname)
    info.size = len(data)
    info.mode = mode
    info.uid = 0
    info.gid = 0
    info.uname = "root"
    info.gname = "root"
    tar.addfile(info, io.BytesIO(data))


def tar_add_dir(tar: tarfile.TarFile, arcname: str, mode: int = 0o755) -> None:
    info = tarfile.TarInfo(name=arcname)
    info.type = tarfile.DIRTYPE
    info.mode = mode
    info.uid = 0
    info.gid = 0
    info.uname = "root"
    info.gname = "root"
    tar.addfile(info)


def parent_dirs(arcname: str) -> list[str]:
    name = arcname.replace("\\", "/").rstrip("/")
    if name.startswith("./"):
        parts = [p for p in name[2:].split("/") if p]
        acc = "."
        dirs = ["."]
    else:
        parts = [p for p in name.split("/") if p]
        acc = ""
        dirs = ["."] if name.startswith(".") else []
    for part in parts[:-1]:
        acc = f"{acc}/{part}" if acc else part
        dirs.append(acc)
    return dirs


def make_tar_gz(members: list[tuple[str, bytes, int]]) -> bytes:
    # Entware opkg не делает mkdir -p: в tar нужны сами каталоги, иначе wfopen.
    dirs: list[str] = []
    seen: set[str] = set()
    for arcname, _, _ in members:
        for d in parent_dirs(arcname):
            if d not in seen:
                seen.add(d)
                dirs.append(d)
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode="w", format=tarfile.GNU_FORMAT) as tar:
        for d in dirs:
            tar_add_dir(tar, d)
        for arcname, data, mode in members:
            tar_add_bytes(tar, arcname, data, mode)
    return gzip.compress(raw.getvalue(), mtime=0)


def gzip_unix(data: bytes) -> bytes:
    buf = io.BytesIO()
    with gzip.GzipFile(fileobj=buf, mode="wb", compresslevel=9, mtime=0) as zf:
        zf.write(data)
    out = bytearray(buf.getvalue())
    if len(out) > 9:
        out[9] = 3
    return bytes(out)


def make_ipk(debian_binary: bytes, control_tar_gz: bytes, data_tar_gz: bytes) -> bytes:
    # Entware opkg: gzip(tar), не OpenWrt-ar. Иначе: Malformed package file.
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode="w", format=tarfile.GNU_FORMAT) as tar:
        tar_add_bytes(tar, "./debian-binary", debian_binary, 0o644)
        tar_add_bytes(tar, "./data.tar.gz", data_tar_gz, 0o644)
        tar_add_bytes(tar, "./control.tar.gz", control_tar_gz, 0o644)
    return gzip_unix(raw.getvalue())


def preinst_script() -> bytes:
    # Мигание на время распаковки data.tar — до Configuring/postinst.
    # Обычный (...)& умирает по SIGHUP при выходе preinst → nohup + trap.
    body = """#!/bin/sh
mkdir -p /opt/var/lib/flashkeen 2>/dev/null || true
_stop=/opt/var/lib/flashkeen/ipk_install_blink.stop
_pidf=/opt/var/lib/flashkeen/ipk_install_blink.pid
_script=/opt/var/lib/flashkeen/ipk_install_blink.sh
rm -f "$_stop"
cat > "$_script" << 'FLASHKEEN_IPK_BLINK'
#!/bin/sh
trap '' HUP INT QUIT
stop=/opt/var/lib/flashkeen/ipk_install_blink.stop
n=0
while [ ! -f "$stop" ]; do
    n=$((n + 1))
    case $((n % 3)) in
        1) d='.' ;;
        2) d='..' ;;
        *) d='...' ;;
    esac
    if [ -w /dev/tty ] 2>/dev/null; then
        printf '\\r\\033[KРаспаковка%s' "$d" >/dev/tty
    fi
    sleep 1
done
if [ -w /dev/tty ] 2>/dev/null; then
    printf '\\r\\033[K' >/dev/tty
fi
exit 0
FLASHKEEN_IPK_BLINK
chmod +x "$_script" 2>/dev/null || true
if command -v nohup >/dev/null 2>&1; then
    nohup "$_script" >/dev/null 2>&1 &
else
    ( trap '' HUP INT; "$_script" ) >/dev/null 2>&1 &
fi
echo $! > "$_pidf" 2>/dev/null || true
exit 0
"""
    return body.replace("\r\n", "\n").encode("utf-8")


def postinst_script(version: str) -> bytes:
    body = f"""#!/bin/sh
ROOT=/opt/share/flashkeen-full
mkdir -p /opt/bin /opt/var/lib/flashkeen 2>/dev/null || true

# Остановить мигание из preinst.
: > /opt/var/lib/flashkeen/ipk_install_blink.stop 2>/dev/null || true
_blink_pid=$(sed -n '1p' /opt/var/lib/flashkeen/ipk_install_blink.pid 2>/dev/null | tr -d '\\r')
case "$_blink_pid" in
    ''|*[!0-9]*) ;;
    *) kill "$_blink_pid" 2>/dev/null || true ;;
esac
rm -f /opt/var/lib/flashkeen/ipk_install_blink.pid 2>/dev/null || true
if [ -w /dev/tty ] 2>/dev/null; then
    printf '\\r\\033[K' >/dev/tty 2>/dev/null || true
fi

if [ ! -f "$ROOT/assets/flashkeen" ]; then
    echo "Файлы установщика не распакованы ($ROOT). Установка не завершена."
    exit 1
fi
if [ -f "$ROOT/assets/flashkeen" ]; then
    cp -f "$ROOT/assets/flashkeen" /opt/bin/flashkeen 2>/dev/null || true
fi
cat > /opt/bin/flash << 'FLASHKEEN_FLASH_WRAPPER'
#!/bin/sh
# Снять устаревший флаг автозапуска postinst (если остался от старых IPK).
rm -f /opt/var/lib/flashkeen/postinst_autostart.flag 2>/dev/null || true
if [ -f /opt/var/lib/flashkeen/installer.flag ] && \
   [ ! -f /opt/var/lib/flashkeen/entware_bootstrap_stamp ]; then
  _w=0
  while [ -f /opt/tmp/opkg.lock ] && [ "$_w" -lt 30 ]; do
    sleep 1
    _w=$((_w + 1))
  done
  sh /opt/bin/flashkeen --install-core-packages || true
fi
exec /opt/bin/flashkeen "$@"
FLASHKEEN_FLASH_WRAPPER
printf '%s\\n' '#!/bin/sh' 'exec env FLASHKEEN_MODE=update /opt/bin/flashkeen "$@"' > /opt/bin/update 2>/dev/null || true
ln -sf /opt/bin/flashkeen /opt/bin/Flashkeen 2>/dev/null || true
chmod +x /opt/bin/flashkeen /opt/bin/flash /opt/bin/update 2>/dev/null || true
# f и F — скрипт-ярлык, как flash. command -v и alias не проверяем.
for _fn in f F; do
  _fpath="/opt/bin/$_fn"
  if [ -L "$_fpath" ]; then
    case "$(readlink "$_fpath" 2>/dev/null)" in
      *flashkeen|*/flash) rm -f "$_fpath" 2>/dev/null || true ;;
      *) echo "Команда $_fn уже занята ($_fpath). Ярлык Flashkeen не создан."; continue ;;
    esac
  elif [ -e "$_fpath" ]; then
    if head -n 5 "$_fpath" 2>/dev/null | grep -q 'exec .*flashkeen'; then
      continue
    fi
    case "$(sed -n '1p' "$_fpath" 2>/dev/null | tr -d '\\r')" in
      '#!'*) echo "Команда $_fn уже занята ($_fpath). Ярлык Flashkeen не создан."; continue ;;
    esac
    if [ ! -f "$_fpath" ]; then
      echo "Команда $_fn уже занята ($_fpath). Ярлык Flashkeen не создан."
      continue
    fi
    rm -f "$_fpath" 2>/dev/null || true
  fi
  if [ -e "$_fpath" ] || [ -L "$_fpath" ]; then
    continue
  fi
  printf '%s\\n' '#!/bin/sh' 'exec "/opt/bin/flashkeen" "$@"' > "$_fpath" 2>/dev/null || true
  chmod +x "$_fpath" 2>/dev/null || true
done
[ -f "$ROOT/assets/keenkit.sh" ] && chmod +x "$ROOT/assets/keenkit.sh" 2>/dev/null || true

# Локальный фид на распакованную папку. Родные src/gz не трогаем.
mkdir -p /opt/etc/opkg 2>/dev/null || true
printf 'src/gz flashkeen_full_all file://%s\\n' "$ROOT/repo/all" > /opt/etc/opkg/00-flashkeen-full.conf 2>/dev/null || true
_lists=$(awk '/^[[:space:]]*lists_dir[[:space:]]/ {{ print $NF; exit }}' /opt/etc/opkg.conf 2>/dev/null)
[ -n "$_lists" ] || _lists=/opt/var/opkg-lists
mkdir -p "$_lists" 2>/dev/null || true
if [ -f "$ROOT/repo/all/Packages.gz" ]; then
  gzip -dc "$ROOT/repo/all/Packages.gz" > "$_lists/flashkeen_full_all" 2>/dev/null || true
elif [ -f "$ROOT/repo/all/Packages" ]; then
  cp -f "$ROOT/repo/all/Packages" "$_lists/flashkeen_full_all" 2>/dev/null || true
fi

: > /opt/var/lib/flashkeen/installer.flag 2>/dev/null || true
: > /opt/var/lib/flashkeen/offline_installer.flag 2>/dev/null || true
rm -f \\
  /opt/var/lib/flashkeen/skip_backup_features.flag \\
  /opt/var/lib/flashkeen/first_run_backup_setup.done \\
  /opt/var/lib/flashkeen/ipk_file_delete_asked.done \\
  /opt/var/lib/flashkeen/installer.bundle_cleaned \\
  /opt/var/lib/flashkeen/entware_bootstrap_stamp \\
  /opt/var/lib/flashkeen/core_packages_install.lock \\
  /opt/var/lib/flashkeen/installer.cleanup.lock \\
  2>/dev/null || true
if [ -n "$FLASHKEEN_INSTALLED_IPK_PATH" ] && [ -f "$FLASHKEEN_INSTALLED_IPK_PATH" ]; then
    printf '%s\\n' "$FLASHKEEN_INSTALLED_IPK_PATH" > /opt/var/lib/flashkeen/pending_ipk_file.path 2>/dev/null || true
fi

echo "Распаковка завершена."
# Не запускать flash в фоне на /dev/tty: после opkg оболочка снова читает TTY.
# Продолжение: install-скрипт делает exec flash, либо команда «… && flash».
rm -f /opt/var/lib/flashkeen/postinst_autostart.flag 2>/dev/null || true
exit 0
"""
    return body.replace("\r\n", "\n").encode("utf-8")


def prerm_script() -> bytes:
    return (
        "#!/bin/sh\n"
        "# Binaries in /opt/bin were copied by postinst and are not owned by this package.\n"
        ": > /opt/var/lib/flashkeen/ipk_install_blink.stop 2>/dev/null || true\n"
        "rm -f /opt/var/lib/flashkeen/postinst_autostart.flag 2>/dev/null || true\n"
        "exit 0\n"
    ).encode("utf-8")


def control_text(version: str, arch: str) -> bytes:
    text = f"""Package: flashkeen-installer
Version: {version}
Section: utils
Architecture: {arch}
Maintainer: Flashkeen
Description: Offline first-install bundle for Flashkeen. After setup, remove this package; Flashkeen stays.
"""
    return text.encode("utf-8")


def normalize_lf(data: bytes) -> bytes:
    if data.startswith(b"\xef\xbb\xbf"):
        data = data[3:]
    return data.replace(b"\r\n", b"\n").replace(b"\r", b"\n")

def replace_once(text: str, old: str, new: str, description: str) -> str:
    count = text.count(old)
    if count != 1:
        raise SystemExit(f"Не удалось безопасно пропатчить B4: {description} (совпадений: {count})")
    return text.replace(old, new, 1)


def patch_b4_installer(raw: bytes) -> bytes:
    text = normalize_lf(raw).decode("utf-8")
    text = replace_once(
        text,
        '''    opkg)
        opkg update >/dev/null 2>&1
        opkg install "$@" >/dev/null 2>&1
        ;;''',
        '''    opkg)
        [ "${B4_OFFLINE:-0}" = "1" ] || opkg update >/dev/null 2>&1
        opkg install "$@" >/dev/null 2>&1
        ;;''',
        "offline opkg update guard",
    )
    text = replace_once(
        text,
        '    ensure_https_support || exit 1\n\n    _keenetic_load_kmods',
        '''    if [ "${B4_OFFLINE:-0}" = "1" ]; then
        log_info "Offline mode: using bundled B4 archive and local Entware feed"
    else
        ensure_https_support || exit 1
    fi

    _keenetic_load_kmods''',
        "offline HTTPS check guard",
    )
    recommended_old = '''        if confirm "Install recommended packages?"; then
            opkg update >/dev/null 2>&1 || true
            for pkg in $rec_missing; do
                log_info "Installing ${pkg}..."
                opkg install "$pkg" >/dev/null 2>&1 && log_ok "Installed ${pkg}" || log_warn "Failed: ${pkg}"
            done
        fi'''
    recommended_new = '''        _install_recommended=0
        if [ "${B4_OFFLINE:-0}" = "1" ]; then
            log_info "Installing recommended packages from the local Entware feed..."
            _install_recommended=1
        elif confirm "Install recommended packages?"; then
            opkg update >/dev/null 2>&1 || true
            _install_recommended=1
        fi
        if [ "$_install_recommended" = "1" ]; then
            for pkg in $rec_missing; do
                log_info "Installing ${pkg}..."
                opkg install "$pkg" >/dev/null 2>&1 && log_ok "Installed ${pkg}" || log_warn "Failed: ${pkg}"
            done
        fi'''
    if text.count(recommended_old) == 2:
        text = text.replace(recommended_old, recommended_new, 1)
    else:
        text = replace_once(text, recommended_old, recommended_new, "offline recommended packages (generic)")
    text = replace_once(text, recommended_old, recommended_new, "offline recommended packages (Keenetic)")
    text = replace_once(
        text,
        '''features_prepare() {
    for f in $ENABLED_FEATURES; do
        type "feature_${f}_prepare" >/dev/null 2>&1 || continue''',
        '''features_prepare() {
    for f in $ENABLED_FEATURES; do
        if [ "${B4_OFFLINE:-0}" = "1" ]; then
            case "$f" in
            geoip | geosite)
                log_info "Skipping network-only ${f} data in offline mode"
                continue
                ;;
            esac
        fi
        type "feature_${f}_prepare" >/dev/null 2>&1 || continue''',
        "skip network-only feature preparation offline",
    )
    text = replace_once(
        text,
        '''features_run() {
    for f in $ENABLED_FEATURES; do
        fname=$(feature_dispatch "$f" name)''',
        '''features_run() {
    for f in $ENABLED_FEATURES; do
        if [ "${B4_OFFLINE:-0}" = "1" ]; then
            case "$f" in
            geoip | geosite)
                log_info "Skipping network-only ${f} data in offline mode"
                continue
                ;;
            esac
        fi
        fname=$(feature_dispatch "$f" name)''',
        "skip network-only features offline",
    )
    text = replace_once(
        text,
        '''    file_name="${BINARY_NAME}-linux-${B4_ARCH}.tar.gz"
    download_url="https://github.com/${REPO_OWNER}/${REPO_NAME}/releases/download/${version}/${file_name}"
    archive_path="${TEMP_DIR}/${file_name}"

    log_info "Downloading b4..."
    if ! fetch_file "$download_url" "$archive_path"; then
        log_err "Download failed for architecture: ${B4_ARCH}"
        exit 1
    fi

    checksum_gate "$archive_path" "${download_url}.sha256" || exit 1''',
        '''    file_name="${BINARY_NAME}-linux-${B4_ARCH}.tar.gz"
    if [ -n "${B4_LOCAL_ARCHIVE:-}" ]; then
        case "$B4_LOCAL_ARCHIVE" in
            /*) ;;
            *) log_err "Bundled B4 archive path must be absolute"; exit 1 ;;
        esac
        [ -f "$B4_LOCAL_ARCHIVE" ] || { log_err "Bundled B4 archive not found"; exit 1; }
        archive_path="$B4_LOCAL_ARCHIVE"
        _b4_sum_file="${B4_LOCAL_ARCHIVE}.sha256"
        [ -f "$_b4_sum_file" ] || { log_err "Bundled B4 checksum not found"; exit 1; }
        _b4_expected=$(awk 'NR==1 {print $1; exit}' "$_b4_sum_file")
        _b4_actual=$(sha256_of "$archive_path") || _b4_actual=""
        [ -n "$_b4_expected" ] && [ "$_b4_expected" = "$_b4_actual" ] || {
            log_err "Bundled B4 checksum mismatch"
            exit 1
        }
        log_ok "Bundled B4 checksum verified"
    else
        download_url="https://github.com/${REPO_OWNER}/${REPO_NAME}/releases/download/${version}/${file_name}"
        archive_path="${TEMP_DIR}/${file_name}"
        log_info "Downloading b4..."
        if ! fetch_file "$download_url" "$archive_path"; then
            log_err "Download failed for architecture: ${B4_ARCH}"
            exit 1
        fi
        checksum_gate "$archive_path" "${download_url}.sha256" || exit 1
    fi''',
        "offline B4 archive install",
    )
    text = replace_once(
        text,
        '''    tar -xzf "$archive_path" || { log_err "Failed to extract archive"; exit 1; }
    rm -f "$archive_path"''',
        '''    tar -xzf "$archive_path" || { log_err "Failed to extract archive"; exit 1; }
    [ -n "${B4_LOCAL_ARCHIVE:-}" ] || rm -f "$archive_path"''',
        "keep bundled B4 archive",
    )
    return text.encode("utf-8")


def load_b4_release() -> tuple[str, bytes]:
    release = json.loads(http_get(B4_RELEASE_API).decode("utf-8"))
    version = str(release.get("tag_name", "")).strip()
    if not version:
        raise SystemExit("В GitHub release B4 отсутствует tag_name")
    print(f"B4 {version}")
    return version, patch_b4_installer(http_get(B4_INSTALLER_URL))


def b4_archive_for_arch(arch_key: str, version: str) -> tuple[str, bytes, bytes]:
    b4_arch = ARCHES[arch_key]["b4_arch"]
    filename = f"b4-linux-{b4_arch}.tar.gz"
    base_url = f"https://github.com/DanielLavrushin/b4/releases/download/{version}"
    cache_dir = CACHE / "b4" / version
    cache_dir.mkdir(parents=True, exist_ok=True)

    archive_path = cache_dir / filename
    checksum_path = cache_dir / f"{filename}.sha256"
    if not archive_path.is_file():
        archive_path.write_bytes(http_get(f"{base_url}/{filename}"))
    if not checksum_path.is_file():
        checksum_path.write_bytes(http_get(f"{base_url}/{filename}.sha256"))

    checksum = checksum_path.read_bytes()
    match = re.search(rb"\b([0-9a-fA-F]{64})\b", checksum)
    if not match:
        raise SystemExit(f"Некорректный SHA-256 для B4 {filename}")
    expected = match.group(1).decode("ascii").lower()
    actual = hashlib.sha256(archive_path.read_bytes()).hexdigest()
    if actual != expected:
        archive_path.unlink(missing_ok=True)
        raise SystemExit(f"SHA-256 B4 {filename} не совпадает с опубликованным")
    print(f"  B4 {filename}: SHA-256 проверен")
    return filename, archive_path.read_bytes(), checksum


def build_arch(
    arch_key: str,
    version: str,
    flashkeen_bytes: bytes,
    keenkit_bytes: bytes,
    b4_version: str,
    b4_installer_bytes: bytes,
) -> Path:
    cfg = ARCHES[arch_key]
    print(f"=== {arch_key} ({cfg['control_arch']}) ===")
    index = load_index(arch_key)
    names = resolve_closure(index, SEED_PACKAGES)
    print(f"  пакетов в установщике оффлайн для Flashkeen: {len(names)}")

    ipk_dir = CACHE / arch_key / "ipk"
    ipk_dir.mkdir(parents=True, exist_ok=True)
    downloaded: list[Path] = []
    for name in names:
        downloaded.append(download_ipk(index[name], ipk_dir))

    pkg_text = subset_packages_text(index, names)
    pkg_gz = gzip.compress(pkg_text.encode("utf-8"), mtime=0)

    data_members: list[tuple[str, bytes, int]] = [
        ("./opt/share/flashkeen-full/assets/flashkeen", flashkeen_bytes, 0o755),
        ("./opt/share/flashkeen-full/assets/keenkit.sh", keenkit_bytes, 0o755),
        ("./opt/share/flashkeen-full/repo/all/Packages", pkg_text.encode("utf-8"), 0o644),
        ("./opt/share/flashkeen-full/repo/all/Packages.gz", pkg_gz, 0o644),
        ("./opt/share/flashkeen-full/assets/b4/install.sh", b4_installer_bytes, 0o755),
        ("./opt/share/flashkeen-full/assets/b4/version", f"{b4_version}\n".encode("utf-8"), 0o644),
    ]
    b4_filename, b4_archive, b4_checksum = b4_archive_for_arch(arch_key, b4_version)
    data_members.extend(
        [
            (f"./opt/share/flashkeen-full/assets/b4/{b4_filename}", b4_archive, 0o644),
            (f"./opt/share/flashkeen-full/assets/b4/{b4_filename}.sha256", b4_checksum, 0o644),
        ]
    )
    for ipk in downloaded:
        data_members.append(
            (f"./opt/share/flashkeen-full/repo/all/{ipk.name}", ipk.read_bytes(), 0o644)
        )

    data_tar_gz = make_tar_gz(data_members)
    control_tar_gz = make_tar_gz(
        [
            ("./control", control_text(version, cfg["control_arch"]), 0o644),
            ("./preinst", preinst_script(), 0o755),
            ("./postinst", postinst_script(version), 0o755),
            ("./prerm", prerm_script(), 0o755),
        ]
    )
    ipk_bytes = make_ipk(b"2.0\n", control_tar_gz, data_tar_gz)

    DIST.mkdir(parents=True, exist_ok=True)
    out_name = f"flashkeen_{version}_{cfg['control_arch']}.ipk"
    out = DIST / out_name
    out.write_bytes(ipk_bytes)
    print(f"  готово: {out} ({out.stat().st_size} байт)")
    return out


# Обычная пересборка: только aarch64 (arm). mips/mipsel: --arch mips или --arch all.
DEFAULT_ARCHES = ("aarch64",)


def main() -> int:
    parser = argparse.ArgumentParser(description="Сборка IPK Flashkeen")
    parser.add_argument(
        "--arch",
        choices=list(ARCHES) + ["all"],
        nargs="+",
        default=list(DEFAULT_ARCHES),
        metavar="ARCH",
        help="архитектура (можно несколько) или all; по умолчанию: aarch64",
    )
    args = parser.parse_args()

    if not FLASHKEEN_SRC.is_file():
        print(f"Нет исходника Flashkeen: {FLASHKEEN_SRC}", file=sys.stderr)
        return 1

    version = read_flashkeen_version(FLASHKEEN_SRC)
    print(f"Версия Flashkeen: {version}")
    flashkeen_bytes = normalize_lf(FLASHKEEN_SRC.read_bytes())
    print("Качаю KeenKit...")
    keenkit_bytes = normalize_lf(http_get(KEENKIT_URL))
    b4_version, b4_installer_bytes = load_b4_release()

    CACHE.mkdir(parents=True, exist_ok=True)
    if "all" in args.arch:
        keys = list(ARCHES)
    else:
        keys = list(args.arch)
    for key in keys:
        build_arch(key, version, flashkeen_bytes, keenkit_bytes, b4_version, b4_installer_bytes)
    install_script = INSTALLERS / "install-ipk-offline.sh"
    if install_script.is_file():
        DIST.mkdir(parents=True, exist_ok=True)
        shutil.copy2(install_script, DIST / "install-ipk-offline.sh")
        print(f"  скрипт: {DIST / 'install-ipk-offline.sh'}")
    print("Сборка завершена.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
