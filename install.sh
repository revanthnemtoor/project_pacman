#!/usr/bin/env bash
# =============================================================================
# Pacman for macOS - Universal Installer & Bootstrapper (ARM64 & x86_64)
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/revanthnemtoor/project_pacman/main/install.sh | bash
#   or locally:
#   ./install.sh
# =============================================================================

set -euo pipefail

PACMAN_PREFIX="${PACMAN_PREFIX:-/opt/pacman}"
PROJECT_REPO_URL="${PROJECT_REPO_URL:-https://github.com/revanthnemtoor/project_pacman.git}"
PACMAN_GIT_URL="${PACMAN_GIT_URL:-https://gitlab.archlinux.org/pacman/pacman.git}"

# Determine script/project directory if running from a local clone
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
else
    SCRIPT_DIR=""
fi

if [ -n "$SCRIPT_DIR" ] && [ -d "$SCRIPT_DIR/core" ]; then
    PROJECT_DIR="$SCRIPT_DIR"
else
    PROJECT_DIR="${PROJECT_DIR:-$HOME/project_pacman}"
fi

# -----------------------------------------------------------------------------
# 1. Detect OS & Architecture (Apple Silicon arm64 & Intel x86_64)
# -----------------------------------------------------------------------------
for arg in "$@"; do
    case "$arg" in
        -y|--yes|--non-interactive|-non-interactive)
            NONINTERACTIVE=1
            ;;
    esac
done

OS_NAME="$(uname -s)"
if [ "$OS_NAME" != "Darwin" ]; then
    echo "Error: This installer is only for macOS (detected: $OS_NAME)."
    exit 1
fi

HOST_ARCH="$(uname -m)"
HW_MODEL="$(sysctl -n hw.model 2>/dev/null || echo 'Mac')"
case "$HOST_ARCH" in
    arm64|aarch64)
        HOST_ARCH="arm64"
        DARWIN_ARCH="darwin_arm64"
        OTHER_ARCH="darwin_x86_64"
        ;;
    x86_64)
        HOST_ARCH="x86_64"
        DARWIN_ARCH="darwin_x86_64"
        OTHER_ARCH="darwin_arm64"
        ;;
    *)
        echo "Error: Unsupported architecture '$HOST_ARCH'. Supported: arm64 (Apple Silicon), x86_64 (Intel)."
        exit 1
        ;;
esac

CHOST="$(cc -dumpmachine 2>/dev/null || echo "${HOST_ARCH}-apple-darwin")"

echo "========================================================"
echo "  Installing Pacman for macOS ($DARWIN_ARCH / Rootless)"
echo "========================================================"
echo "  Mac Model     : $HW_MODEL"
echo "  Host Arch     : $HOST_ARCH ($DARWIN_ARCH)"
echo "  Install Prefix: $PACMAN_PREFIX"
echo "  Project Dir   : $PROJECT_DIR"
echo "========================================================"

# -----------------------------------------------------------------------------
# Interactive Prompts: Continue / Install & PATH Configuration
# -----------------------------------------------------------------------------
TTY_INPUT=""
if [ -e /dev/tty ]; then
    TTY_INPUT="/dev/tty"
fi

if [ -z "${NONINTERACTIVE:-}" ] && [ -n "$TTY_INPUT" ]; then
    echo ""
    echo "Do you want to proceed with the installation?"
    echo "  [1] Continue with Installation (default)"
    echo "  [2] Cancel / Exit"
    printf "Select option [1-2, default: 1]: "
    read -r PROCEED_OPT < "$TTY_INPUT" || PROCEED_OPT="1"
    case "${PROCEED_OPT:-1}" in
        1|[yY]|[yY][eE][sS]|"")
            echo "-> Proceeding with installation..."
            ;;
        2|[nN]|[nN][oO]|"q"|"quit"|"exit")
            echo "-> Installation cancelled by user."
            exit 0
            ;;
        *)
            echo "-> Invalid option '$PROCEED_OPT'. Aborting installation."
            exit 1
            ;;
    esac

    echo ""
    echo "How would you like to configure /opt/pacman/bin in your PATH?"
    echo "  [1] Top Priority  - Prepend to PATH (/opt/pacman tools take precedence over macOS system tools) [default]"
    echo "  [2] Add to PATH   - Append to PATH (system tools take precedence, pacman tools used as fallback)"
    echo "  [3] Skip PATH     - Do not modify shell profile files"
    printf "Select option [1-3, default: 1]: "
    read -r PATH_OPT < "$TTY_INPUT" || PATH_OPT="1"
    case "${PATH_OPT:-1}" in
        1|"")
            PATH_PRIORITY="top"
            echo "-> Selected: Top priority (prepended to PATH)"
            ;;
        2)
            PATH_PRIORITY="append"
            echo "-> Selected: Standard priority (appended to PATH)"
            ;;
        3)
            PATH_PRIORITY="skip"
            echo "-> Selected: Skip PATH configuration"
            ;;
        *)
            echo "-> Invalid option '$PATH_OPT'. Defaulting to Top Priority."
            PATH_PRIORITY="top"
            ;;
    esac
else
    echo "-> Non-interactive mode detected: continuing with defaults (Top Priority PATH)..."
    PATH_PRIORITY="${PATH_PRIORITY:-top}"
fi

# -----------------------------------------------------------------------------
# 2. Clone project_pacman if running via curl | bash
# -----------------------------------------------------------------------------
if [ ! -d "$PROJECT_DIR/core" ]; then
    echo "-> Cloning project_pacman repository to $PROJECT_DIR..."
    git clone "$PROJECT_REPO_URL" "$PROJECT_DIR"
else
    if [ -d "$PROJECT_DIR/.git" ] && [ "$PROJECT_DIR" != "${SCRIPT_DIR:-}" ]; then
        echo "-> Updating existing clone at $PROJECT_DIR..."
        git -C "$PROJECT_DIR" pull --ff-only origin main 2>/dev/null || true
    fi
fi

# -----------------------------------------------------------------------------
# 3. Set up /opt/pacman owned by current user (rootless operation)
# -----------------------------------------------------------------------------
CURRENT_USER="$(whoami)"
CURRENT_GROUP="$(id -gn)"

if [ ! -d "$PACMAN_PREFIX" ] || [ ! -w "$PACMAN_PREFIX" ]; then
    echo "-> Setting up $PACMAN_PREFIX owned by $CURRENT_USER:$CURRENT_GROUP..."
    if sudo -n true 2>/dev/null; then
        sudo mkdir -p "$PACMAN_PREFIX"
        sudo chown -R "$CURRENT_USER:$CURRENT_GROUP" "$PACMAN_PREFIX"
    elif command -v osascript >/dev/null 2>&1; then
        osascript -e "do shell script \"mkdir -p '$PACMAN_PREFIX' && chown -R '$CURRENT_USER:$CURRENT_GROUP' '$PACMAN_PREFIX'\" with administrator privileges" || {
            sudo mkdir -p "$PACMAN_PREFIX"
            sudo chown -R "$CURRENT_USER:$CURRENT_GROUP" "$PACMAN_PREFIX"
        }
    else
        sudo mkdir -p "$PACMAN_PREFIX"
        sudo chown -R "$CURRENT_USER:$CURRENT_GROUP" "$PACMAN_PREFIX"
    fi
fi

mkdir -p \
    "$PACMAN_PREFIX/bin" \
    "$PACMAN_PREFIX/sbin" \
    "$PACMAN_PREFIX/include" \
    "$PACMAN_PREFIX/lib/pkgconfig" \
    "$PACMAN_PREFIX/share/pkgconfig" \
    "$PACMAN_PREFIX/etc/pacman.d/gnupg" \
    "$PACMAN_PREFIX/etc/pacman.d/hooks" \
    "$PACMAN_PREFIX/var/lib/pacman" \
    "$PACMAN_PREFIX/var/cache/pacman/pkg" \
    "$PACMAN_PREFIX/var/log"

export PATH="/opt/homebrew/bin:/usr/local/bin:/opt/local/bin:$PATH:$PACMAN_PREFIX/bin"

BOOTSTRAP_MODE="source"
BOOTSTRAP_DEP_PKGS=()
BOOTSTRAP_PACMAN_PKG=""

if [ "${BOOTSTRAP_FROM_SOURCE:-0}" != "1" ] \
    && [ "$PACMAN_PREFIX" = "/opt/pacman" ] \
    && [ -f "$PROJECT_DIR/core/core-${DARWIN_ARCH}.db.tar.gz" ] \
    && command -v zstd >/dev/null 2>&1 \
    && command -v python3 >/dev/null 2>&1; then
    BOOTSTRAP_MODE="prebuilt"
    echo "-> Bootstrapping pacman runtime closure from prebuilt core packages ($DARWIN_ARCH)..."

    BOOTSTRAP_LIST="$(python3 - "$PROJECT_DIR/core" "$DARWIN_ARCH" << 'PYEOF'
import os
import re
import sys
import tarfile

core_dir, arch = sys.argv[1], sys.argv[2]
db_path = os.path.join(core_dir, f"core-{arch}.db.tar.gz")

with tarfile.open(db_path, "r:gz") as tf:
    pkgs = {}
    provides = {}
    for member in tf.getmembers():
        if not member.name.endswith("/desc"):
            continue
        text = tf.extractfile(member).read().decode("utf-8", "replace")
        sections = {}
        cur = None
        for line in text.splitlines():
            if line.startswith("%") and line.endswith("%"):
                cur = line.strip("%")
                sections[cur] = []
            elif cur and line:
                sections[cur].append(line)
        name = sections["NAME"][0]
        pkgs[name] = {
            "filename": sections["FILENAME"][0],
            "depends": sections.get("DEPENDS", []),
        }
        for prov in sections.get("PROVIDES", []):
            pname = re.split(r"[<>=]", prov)[0]
            provides.setdefault(pname, []).append(name)

def resolve_dep(dep):
    base = re.split(r"[<>=]", dep)[0]
    if base in pkgs:
        return base
    if base in provides:
        return provides[base][0]
    # Soname deps (e.g. libarchive.so=13-64) may duplicate a package already in depends
    if ".so" in base or ".dylib" in base:
        return None
    raise RuntimeError(f"Missing core bootstrap dependency: {dep}")

seen = set()
stack = [seed for seed in ("pacman", "ncurses", "mpfr", "pcre2") if seed in pkgs]
while stack:
    cur = stack.pop()
    if cur in seen:
        continue
    seen.add(cur)
    for dep in pkgs[cur]["depends"]:
        target = resolve_dep(dep)
        if target and target not in seen:
            stack.append(target)

for name in sorted(seen):
    pkg_file = os.path.join(core_dir, pkgs[name]["filename"])
    if not os.path.isfile(pkg_file):
        raise RuntimeError(f"Missing prebuilt package archive: {pkg_file}")
    role = "PACMAN" if name == "pacman" else "DEP"
    print(f"{role}\t{pkg_file}")
PYEOF
)"

    while IFS=$'\t' read -r role pkg_file; do
        [ -n "$pkg_file" ] || continue
        if [ "$role" = "PACMAN" ]; then
            BOOTSTRAP_PACMAN_PKG="$pkg_file"
        else
            BOOTSTRAP_DEP_PKGS+=("$pkg_file")
        fi
    done <<< "$BOOTSTRAP_LIST"

    if [ -z "$BOOTSTRAP_PACMAN_PKG" ] || [ "${#BOOTSTRAP_DEP_PKGS[@]}" -eq 0 ]; then
        echo "Error: Failed to resolve prebuilt pacman bootstrap packages."
        exit 1
    fi

    echo "   Extracting ${#BOOTSTRAP_DEP_PKGS[@]} runtime dependencies + pacman into $PACMAN_PREFIX..."
    for pkg_file in "${BOOTSTRAP_DEP_PKGS[@]}" "$BOOTSTRAP_PACMAN_PKG"; do
        zstd -dc "$pkg_file" | tar -xpf - -C "$PACMAN_PREFIX" --strip-components=2 \
            --exclude='.PKGINFO' \
            --exclude='.BUILDINFO' \
            --exclude='.MTREE' \
            --exclude='.INSTALL' \
            --exclude='.Changelog' \
            --exclude='opt/pacman/share/info/dir'
    done
else
# -----------------------------------------------------------------------------
# 4. Clone & Patch Pacman Source inside $PROJECT_DIR/pacman
# -----------------------------------------------------------------------------
if ! command -v meson >/dev/null 2>&1 || ! command -v ninja >/dev/null 2>&1; then
    echo "Error: Source bootstrap requires 'meson' and 'ninja' (or prebuilt core packages + 'zstd')."
    exit 1
fi
PACMAN_SRC_DIR="$PROJECT_DIR/pacman"
if [ ! -d "$PACMAN_SRC_DIR/src" ]; then
    echo "-> Cloning upstream pacman source into $PACMAN_SRC_DIR..."
    git clone --depth 1 "$PACMAN_GIT_URL" "$PACMAN_SRC_DIR"
fi

echo "-> Ensuring macOS rootless & multi-arch patches in $PACMAN_SRC_DIR..."
python3 - "$PACMAN_SRC_DIR" << 'PYEOF'
import sys
from pathlib import Path

src = Path(sys.argv[1])

# 1. src/pacman/util.c: needs_root() -> return 0 on macOS
util_c = src / "src/pacman/util.c"
if util_c.exists():
    txt = util_c.read_text()
    if "#ifdef __APPLE__" not in txt and "int needs_root(void)" in txt:
        txt = txt.replace(
            "int needs_root(void)\n{",
            "int needs_root(void)\n{\n#ifdef __APPLE__\n\treturn 0;\n#endif",
            1,
        )
        util_c.write_text(txt)

# 2. src/pacman/conf.c: auto-detect darwin_<arch>, strip -darwin_<arch> on xfercommand & allow running without gpgme
conf_c = src / "src/pacman/conf.c"
if conf_c.exists():
    txt = conf_c.read_text()
    old_xfer = """\tfilename = get_filename(url);
\tif(!filename) {
\t\treturn -1;
\t}"""
    new_xfer = """\tfilename = get_filename(url);
\tif(!filename) {
\t\treturn -1;
\t}

#ifdef __APPLE__
\tchar clean_filename[PATH_MAX];
\tint is_sig = (strstr(filename, ".sig") != NULL);
\tconst char *sig_suffix = is_sig ? ".sig" : "";

\tif (strstr(filename, "-darwin_x86_64.db.tar.gz")) {
\t\tsnprintf(clean_filename, sizeof(clean_filename), "%.*s.db%s",
\t\t\t(int)(strstr(filename, "-darwin_x86_64.db.tar.gz") - filename), filename, sig_suffix);
\t\tfilename = clean_filename;
\t} else if (strstr(filename, "-darwin_arm64.db.tar.gz")) {
\t\tsnprintf(clean_filename, sizeof(clean_filename), "%.*s.db%s",
\t\t\t(int)(strstr(filename, "-darwin_arm64.db.tar.gz") - filename), filename, sig_suffix);
\t\tfilename = clean_filename;
\t} else if (strstr(filename, "-darwin_x86_64.files.tar.gz")) {
\t\tsnprintf(clean_filename, sizeof(clean_filename), "%.*s.files%s",
\t\t\t(int)(strstr(filename, "-darwin_x86_64.files.tar.gz") - filename), filename, sig_suffix);
\t\tfilename = clean_filename;
\t} else if (strstr(filename, "-darwin_arm64.files.tar.gz")) {
\t\tsnprintf(clean_filename, sizeof(clean_filename), "%.*s.files%s",
\t\t\t(int)(strstr(filename, "-darwin_arm64.files.tar.gz") - filename), filename, sig_suffix);
\t\tfilename = clean_filename;
\t}
#endif"""
    if "clean_filename" not in txt and old_xfer in txt:
        txt = txt.replace(old_xfer, new_xfer, 1)
    if "darwin_%s" not in txt and 'strcmp(arch, "auto") == 0' in txt:
        txt = txt.replace(
            "\t\tarch = newarch;\n\t}",
            '\t\tarch = newarch;\n#ifdef __APPLE__\n\t\tchar darwin_arch[64];\n\t\tsnprintf(darwin_arch, sizeof(darwin_arch), "darwin_%s", arch);\n\t\tconfig->architectures = alpm_list_add(config->architectures, strdup(darwin_arch));\n#endif\n\t}',
            1,
        )
    if "level = 0;" not in txt and "ALPM_CAPABILITY_SIGNATURES" in txt:
        old_block = """\tif(!(alpm_capabilities() & ALPM_CAPABILITY_SIGNATURES) &&
\t\t\tlevel & (ALPM_SIG_PACKAGE | ALPM_SIG_DATABASE)) {
\t\tpm_printf(ALPM_LOG_ERROR,
\t\t\t\t_("config file %s, line %d: '%s' option invalid, no signature support\\n"),
\t\t\t\tfile, linenum, "SigLevel");
\t\tret = 1;
\t}"""
        new_block = """\tif(!(alpm_capabilities() & ALPM_CAPABILITY_SIGNATURES)) {
#ifdef __APPLE__
\t\tlevel = 0;
#else
\t\tif(level & (ALPM_SIG_PACKAGE | ALPM_SIG_DATABASE)) {
\t\t\tpm_printf(ALPM_LOG_ERROR,
\t\t\t\t\t_("config file %s, line %d: '%s' option invalid, no signature support\\n"),
\t\t\t\t\tfile, linenum, "SigLevel");
\t\t\tret = 1;
\t\t}
#endif
\t}"""
        txt = txt.replace(old_block, new_block)
    conf_c.write_text(txt)

# 3. lib/libalpm/add.c: only use ARCHIVE_EXTRACT_OWNER when getuid() == 0
add_c = src / "lib/libalpm/add.c"
if add_c.exists():
    txt = add_c.read_text()
    old_flags = """\tconst int archive_flags = ARCHIVE_EXTRACT_OWNER |
\t                          ARCHIVE_EXTRACT_PERM |
\t                          ARCHIVE_EXTRACT_TIME |
\t                          ARCHIVE_EXTRACT_UNLINK |
\t                          ARCHIVE_EXTRACT_XATTR |
\t                          ARCHIVE_EXTRACT_SECURE_SYMLINKS;"""
    new_flags = """\tint archive_flags = ARCHIVE_EXTRACT_PERM |
\t                    ARCHIVE_EXTRACT_TIME |
\t                    ARCHIVE_EXTRACT_UNLINK |
\t                    ARCHIVE_EXTRACT_XATTR |
\t                    ARCHIVE_EXTRACT_SECURE_SYMLINKS;
\tif(getuid() == 0) {
\t\tarchive_flags |= ARCHIVE_EXTRACT_OWNER;
\t}"""
    if old_flags in txt:
        add_c.write_text(txt.replace(old_flags, new_flags))

# 4. scripts/pacman-key.sh.in: disable EUID != 0 requirement
pkey = src / "scripts/pacman-key.sh.in"
if pkey.exists():
    txt = pkey.read_text()
    if "&& false && EUID != 0 )); then" not in txt:
        txt = txt.replace("&& EUID != 0 )); then", "&& false && EUID != 0 )); then")
        pkey.write_text(txt)

# 5. scripts/repo-add.sh.in: bsdtar -tqf -> bsdtar -tf & shasum fallback
repoadd = src / "scripts/repo-add.sh.in"
if repoadd.exists():
    txt = repoadd.read_text()
    txt = txt.replace("bsdtar -tqf", "bsdtar -tf")
    txt = txt.replace('csize=$(wc -c < "$pkgfile")', 'csize=$(wc -c < "$pkgfile" | tr -d \'[:space:]\')')
    txt = txt.replace('sha256sum=$(sha256sum "$pkgfile")', 'sha256sum=$(sha256sum "$pkgfile" 2>/dev/null || shasum -a 256 "$pkgfile")')
    repoadd.write_text(txt)

# 6. scripts/makepkg.sh.in & scripts/libmakepkg/executable/fakeroot.sh.in: rootless Darwin builds & shasum fallback
mkpkg = src / "scripts/makepkg.sh.in"
if mkpkg.exists():
    txt = mkpkg.read_text()
    old_enter = """enter_fakeroot() {
\tmsg "$(gettext "Entering %s environment...")" "fakeroot"
\tfakeroot -- bash -$- "${BASH_SOURCE[0]}" -F "${ARGLIST[@]}" || exit $?
}"""
    new_enter = """enter_fakeroot() {
\tif [[ "$(uname -s)" != "Darwin" ]] && type -p fakeroot >/dev/null; then
\t\tmsg "$(gettext "Entering %s environment...")" "fakeroot"
\t\tfakeroot -- bash -$- "${BASH_SOURCE[0]}" -F "${ARGLIST[@]}" || exit $?
\telse
\t\tmsg "$(gettext "Entering %s environment...")" "rootless-macos"
\t\tFAKEROOTKEY=1 bash -$- "${BASH_SOURCE[0]}" -F "${ARGLIST[@]}" || exit $?
\tfi
}"""
    if "rootless-macos" not in txt and old_enter in txt:
        txt = txt.replace(old_enter, new_enter, 1)
    txt = txt.replace(
        'printf "# using %s\\n" "$(fakeroot -v)"',
        'printf "# using %s\\n" "$(fakeroot -v 2>/dev/null || echo \'rootless-macos\')"',
    )
    txt = txt.replace(
        'local sum="$(sha256sum "${BUILDFILE}")"',
        'local sum="$(sha256sum "${BUILDFILE}" 2>/dev/null || shasum -a 256 "${BUILDFILE}")"',
    )
    old_touch = """\t# ensure all elements of the package have the same mtime
\tfind . -exec touch -h -d @$SOURCE_DATE_EPOCH {} +

\tmsg2 "$(gettext "Generating .MTREE file...")"
\tlist_package_files | LANG=C bsdtar -cnf - --format=mtree \\
\t\t--options='!all,use-set,type,uid,gid,mode,time,size,sha256,link' \\
\t\t--null --files-from - --exclude .MTREE | gzip -c -f -n > .MTREE
\ttouch -d @$SOURCE_DATE_EPOCH .MTREE"""
    new_touch = """\t# ensure all elements of the package have the same mtime (macOS BSD touch + GNU touch compatible)
\tlocal _touch_time=$(date -u -r "$SOURCE_DATE_EPOCH" +%Y%m%d%H%M.%S 2>/dev/null || date -u -d "@$SOURCE_DATE_EPOCH" +%Y%m%d%H%M.%S 2>/dev/null)
\tif [[ -n $_touch_time ]]; then
\t\tfind . -exec touch -h -t "$_touch_time" {} + 2>/dev/null || true
\tfi

\tmsg2 "$(gettext "Generating .MTREE file...")"
\tlist_package_files | LANG=C bsdtar -cnf - --format=mtree \\
\t\t--options='!all,use-set,type,uid,gid,mode,time,size,sha256,link' \\
\t\t--null --files-from - --exclude .MTREE | gzip -c -f -n > .MTREE
\tif [[ -n $_touch_time ]]; then
\t\ttouch -t "$_touch_time" .MTREE 2>/dev/null || true
\tfi"""
    if "_touch_time" not in txt and old_touch in txt:
        txt = txt.replace(old_touch, new_touch, 1)
    mkpkg.write_text(txt)

meson_b = src / "meson.build"
if meson_b.exists():
    txt = meson_b.read_text()
    if "carch = 'darwin_' + carch" not in txt:
        txt = txt.replace(
            "carch = chost.split('-')[0]",
            "carch = chost.split('-')[0]\nif os.startswith('darwin')\n  carch = 'darwin_' + carch\nendif",
            1,
        )
        meson_b.write_text(txt)

froot = src / "scripts/libmakepkg/executable/fakeroot.sh.in"
if froot.exists():
    txt = froot.read_text()
    if 'uname -s' not in txt:
        txt = txt.replace(
            "executable_fakeroot() {\n",
            'executable_fakeroot() {\n\tif [[ "$(uname -s)" == "Darwin" ]]; then return 0; fi\n',
        )
        froot.write_text(txt)

# 7. scripts/libmakepkg/util/dirsize.sh.in: strip whitespace from BSD wc -c
dsize = src / "scripts/libmakepkg/util/dirsize.sh.in"
if dsize.exists():
    txt = dsize.read_text()
    if "tr -d" not in txt:
        txt = txt.replace("} | wc -c", "} | wc -c | tr -d '[:space:]'")
        dsize.write_text(txt)

# 8. lib/libalpm/be_sync.c: request <repo>-darwin_<arch>.db.tar.gz from remote servers
besync = src / "lib/libalpm/be_sync.c"
if besync.exists():
    txt = besync.read_text()
    if "sys/utsname.h" not in txt:
        txt = txt.replace("#include <sys/stat.h>\n", "#include <sys/stat.h>\n#include <sys/utsname.h>\n", 1)
    old_sync = """\t\tlen = strlen(db->treename) + strlen(dbext) + 1;
\t\tMALLOC(payload->filepath, len,
\t\t\tFREE(payload); GOTO_ERR(handle, ALPM_ERR_MEMORY, cleanup));
\t\tsnprintf(payload->filepath, len, "%s%s", db->treename, dbext);

\t\tSTRDUP(payload->remote_name, payload->filepath,
\t\t\t_alpm_dload_payload_reset(payload); FREE(payload);
\t\t\tGOTO_ERR(handle, ALPM_ERR_MEMORY, cleanup));"""
    new_sync = """#ifdef __APPLE__
\t\tstruct utsname un;
\t\tuname(&un);
\t\tconst char *mac_arch = (strcmp(un.machine, "arm64") == 0 || strcmp(un.machine, "aarch64") == 0) ? "darwin_arm64" : "darwin_x86_64";
\t\tconst char *ext_arch = (strcmp(dbext, ".files") == 0) ? ".files.tar.gz" : ".db.tar.gz";
\t\tlen = strlen(db->treename) + 1 + strlen(mac_arch) + strlen(ext_arch) + 1;
\t\tMALLOC(payload->filepath, len,
\t\t\tFREE(payload); GOTO_ERR(handle, ALPM_ERR_MEMORY, cleanup));
\t\tsnprintf(payload->filepath, len, "%s-%s%s", db->treename, mac_arch, ext_arch);

\t\tsize_t rlen = strlen(db->treename) + strlen(dbext) + 1;
\t\tMALLOC(payload->remote_name, rlen,
\t\t\t_alpm_dload_payload_reset(payload); FREE(payload);
\t\t\tGOTO_ERR(handle, ALPM_ERR_MEMORY, cleanup));
\t\tsnprintf(payload->remote_name, rlen, "%s%s", db->treename, dbext);
#else
""" + old_sync + "\n#endif"
    if "#ifdef __APPLE__" not in txt and old_sync in txt:
        txt = txt.replace(old_sync, new_sync, 1)
    besync.write_text(txt)
PYEOF

# -----------------------------------------------------------------------------
# 5. Build and Install Pacman via Meson + Ninja
# -----------------------------------------------------------------------------
echo "-> Building and installing pacman to $PACMAN_PREFIX..."
export PATH="/opt/homebrew/bin:/usr/local/bin:/opt/local/bin:$PATH:$PACMAN_PREFIX/bin"

PKG_DIRS=""
for d in \
    /opt/homebrew/opt/libarchive/lib/pkgconfig \
    /opt/homebrew/opt/curl/lib/pkgconfig \
    /opt/homebrew/opt/openssl@3/lib/pkgconfig \
    /opt/homebrew/opt/openssl@4/lib/pkgconfig \
    /opt/homebrew/lib/pkgconfig \
    /usr/local/opt/libarchive/lib/pkgconfig \
    /usr/local/opt/curl/lib/pkgconfig \
    /usr/local/opt/openssl@3/lib/pkgconfig \
    /usr/local/opt/openssl@4/lib/pkgconfig \
    /usr/local/lib/pkgconfig \
    /opt/local/lib/pkgconfig; do
    if [ -d "$d" ]; then
        PKG_DIRS="${PKG_DIRS:+$PKG_DIRS:}$d"
    fi
done
export PKG_CONFIG_PATH="${PKG_DIRS}${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"

CFLAGS_EXTRA=""
LDFLAGS_EXTRA="-liconv -lintl"
for p in /opt/homebrew /usr/local /opt/local /opt/homebrew/opt/gettext /usr/local/opt/gettext /opt/homebrew/opt/libarchive /usr/local/opt/libarchive; do
    [ -d "$p/include" ] && CFLAGS_EXTRA="$CFLAGS_EXTRA -I$p/include"
    [ -d "$p/lib" ] && LDFLAGS_EXTRA="$LDFLAGS_EXTRA -L$p/lib"
done
export CFLAGS="${CFLAGS:-} $CFLAGS_EXTRA"
export LDFLAGS="${LDFLAGS:-} $LDFLAGS_EXTRA"

cd "$PACMAN_SRC_DIR"
if [ ! -f build/build.ninja ]; then
    meson setup build \
        --prefix="$PACMAN_PREFIX" \
        --sysconfdir="$PACMAN_PREFIX/etc" \
        --localstatedir="$PACMAN_PREFIX/var" \
        -Dpkg-ext=.pkg.tar.zst \
        -Dcrypto=openssl \
        -Ddoc=disabled \
        -Dgpgme=enabled
fi
ninja -C build install
fi

# -----------------------------------------------------------------------------
# 6. Activate Pre-Built Architecture Repo Databases (No repo-add Needed)
# -----------------------------------------------------------------------------
echo "-> Activating pre-built $DARWIN_ARCH databases in core/ and extra/..."
# Remove incompatible packages from pacman cache and sync state
rm -f "$PACMAN_PREFIX/var/cache/pacman/pkg/"*-"${OTHER_ARCH}".pkg.tar.zst* 2>/dev/null || true
rm -f "$PACMAN_PREFIX/var/lib/pacman/sync/"*.db* 2>/dev/null || true

# If running via curl | bash (or if CLEAN_OTHER_ARCH=1), remove other-arch packages from disk
if [ -z "$SCRIPT_DIR" ] || [ "${CLEAN_OTHER_ARCH:-0}" = "1" ]; then
    echo "   Removing $OTHER_ARCH packages from local clone..."
    rm -f "$PROJECT_DIR/core/"*-"${OTHER_ARCH}".pkg.tar.zst* 2>/dev/null || true
    rm -f "$PROJECT_DIR/extra/"*-"${OTHER_ARCH}".pkg.tar.zst* 2>/dev/null || true
fi

activate_prebuilt_db() {
    local repo_dir="$1"
    local repo_name="$2"
    mkdir -p "$repo_dir"

    if [ -f "$repo_dir/${repo_name}-${DARWIN_ARCH}.db.tar.gz" ]; then
        rm -f "$repo_dir/${repo_name}.db" "$repo_dir/${repo_name}.db.tar.gz"
        cp "$repo_dir/${repo_name}-${DARWIN_ARCH}.db.tar.gz" "$repo_dir/${repo_name}.db.tar.gz"
        cp "$repo_dir/${repo_name}-${DARWIN_ARCH}.db.tar.gz" "$repo_dir/${repo_name}.db"
    fi
    if [ -f "$repo_dir/${repo_name}-${DARWIN_ARCH}.files.tar.gz" ]; then
        rm -f "$repo_dir/${repo_name}.files" "$repo_dir/${repo_name}.files.tar.gz"
        cp "$repo_dir/${repo_name}-${DARWIN_ARCH}.files.tar.gz" "$repo_dir/${repo_name}.files.tar.gz"
        cp "$repo_dir/${repo_name}-${DARWIN_ARCH}.files.tar.gz" "$repo_dir/${repo_name}.files"
    fi
}

activate_prebuilt_db "$PROJECT_DIR/core" "core"
activate_prebuilt_db "$PROJECT_DIR/extra" "extra"

# -----------------------------------------------------------------------------
# 7. Configure mirrorlist, pacman.conf & makepkg.conf Exclusively for Current Arch
# -----------------------------------------------------------------------------
mkdir -p "$PACMAN_PREFIX/etc/pacman.d"
if [ ! -f "$PACMAN_PREFIX/etc/pacman.d/mirrorlist" ]; then
    if [ -f "$PROJECT_DIR/configs/mirrorlist" ]; then
        cp "$PROJECT_DIR/configs/mirrorlist" "$PACMAN_PREFIX/etc/pacman.d/mirrorlist"
    else
        cat << 'EOF' > "$PACMAN_PREFIX/etc/pacman.d/mirrorlist"
#
# /opt/pacman/etc/pacman.d/mirrorlist
# Official project_pacman macOS Mirror List
#

Server = https://raw.githubusercontent.com/revanthnemtoor/project_pacman/main/$repo
Server = https://revanthnemtoor.github.io/project_pacman/$repo
EOF
    fi
fi

echo "-> Writing $PACMAN_PREFIX/etc/pacman.conf (Architecture = $DARWIN_ARCH $HOST_ARCH any)..."
cat << EOF > "$PACMAN_PREFIX/etc/pacman.conf"
#
# $PACMAN_PREFIX/etc/pacman.conf
# Native macOS Pacman Configuration ($DARWIN_ARCH Only - Prevents Cross-Arch Crashes)
#

[options]
RootDir     = /
DBPath      = $PACMAN_PREFIX/var/lib/pacman/
CacheDir    = $PACMAN_PREFIX/var/cache/pacman/pkg/
LogFile     = $PACMAN_PREFIX/var/log/pacman.log
GPGDir      = $PACMAN_PREFIX/etc/pacman.d/gnupg/
HookDir     = $PACMAN_PREFIX/etc/pacman.d/hooks/
HoldPkg     = pacman
Architecture = auto any
#XferCommand = /usr/bin/curl -L -C - -f -o %o %u

Color
CheckSpace
ParallelDownloads = 5

SigLevel    = Required DatabaseOptional
LocalFileSigLevel = Required
RemoteFileSigLevel = Required
NoExtract   = opt/pacman/share/info/dir

[core]
SigLevel = PackageRequired DatabaseOptional
Include = $PACMAN_PREFIX/etc/pacman.d/mirrorlist

[extra]
SigLevel = PackageRequired DatabaseOptional
Include = $PACMAN_PREFIX/etc/pacman.d/mirrorlist
EOF

cp "$PACMAN_PREFIX/etc/pacman.conf" "$PROJECT_DIR/configs/pacman.conf" 2>/dev/null || true

# Ensure makepkg.conf has CARCH set to current darwin architecture and !strip
configure_makepkg_conf() {
    local makepkg_conf="$PACMAN_PREFIX/etc/makepkg.conf"
    [ -f "$makepkg_conf" ] || return 0

    local -a sed_inplace
    if sed --version 2>/dev/null | grep -q GNU; then
        sed_inplace=(-i)
    else
        sed_inplace=(-i '')
    fi
    sed "${sed_inplace[@]}" "s/^CARCH=.*/CARCH=\"$DARWIN_ARCH\"/" "$makepkg_conf" || true
    sed "${sed_inplace[@]}" "s/^CHOST=.*/CHOST=\"$CHOST\"/" "$makepkg_conf" || true
    sed "${sed_inplace[@]}" "s/^OPTIONS=(strip /OPTIONS=(!strip /" "$makepkg_conf" || true
    sed "${sed_inplace[@]}" 's|^PURGE_TARGETS=.*|PURGE_TARGETS=(usr/{,share}/info/dir opt/pacman/share/info/dir .packlist *.pod)|' "$makepkg_conf" || true
    sed "${sed_inplace[@]}" "s|^PKGEXT=.*|PKGEXT='.pkg.tar.zst'|" "$makepkg_conf" || true
    local git_user_name git_user_email resolved_packager packager_val
    git_user_name="$(git config user.name 2>/dev/null || true)"
    git_user_email="$(git config user.email 2>/dev/null || true)"
    if [ -n "$git_user_name" ] && [ -n "$git_user_email" ]; then
        resolved_packager="$git_user_name <$git_user_email>"
    elif [ -n "$git_user_name" ]; then
        resolved_packager="$git_user_name"
    else
        resolved_packager="Revanth Reddy Nemtoor <developerrevanth123@gmail.com>"
    fi
    packager_val="${PACKAGER:-$resolved_packager}"
    sed "${sed_inplace[@]}" "s/^#*PACKAGER=.*/PACKAGER=\"$packager_val\"/" "$makepkg_conf" || true
}
configure_makepkg_conf

# -----------------------------------------------------------------------------
# 8. Configure PATH (Fish, Zsh, Bash) based on user selection
# -----------------------------------------------------------------------------
if [ "$PATH_PRIORITY" = "skip" ]; then
    echo "-> Skipping shell configuration file modifications as requested."
    echo "   To use pacman manually, add to your shell profile:"
    echo "     export PATH=\"$PACMAN_PREFIX/bin:$PACMAN_PREFIX/sbin:\$PATH\""
elif [ "$PATH_PRIORITY" = "append" ]; then
    echo "-> Adding $PACMAN_PREFIX/bin to PATH (Standard Priority - appended to PATH)..."

    # Fish shell (append to PATH)
    FISH_CONFIG="$HOME/.config/fish/config.fish"
    mkdir -p "$(dirname "$FISH_CONFIG")"
    if [ -f "$FISH_CONFIG" ]; then
        /usr/bin/grep -v "$PACMAN_PREFIX/bin" "$FISH_CONFIG" | /usr/bin/grep -v "# Pacman for macOS" > "${FISH_CONFIG}.tmp" || true
        {
            cat "${FISH_CONFIG}.tmp"
            echo ""
            echo "# Pacman for macOS (Standard Priority in PATH)"
            echo "fish_add_path -g -a $PACMAN_PREFIX/bin $PACMAN_PREFIX/sbin"
            echo "set -gx GIT_EXEC_PATH $PACMAN_PREFIX/libexec/git-core"
            echo "set -gx GIT_TEMPLATE_DIR $PACMAN_PREFIX/share/git-core/templates"
        } > "$FISH_CONFIG"
        rm -f "${FISH_CONFIG}.tmp"
    else
        {
            echo "# Pacman for macOS (Standard Priority in PATH)"
            echo "fish_add_path -g -a $PACMAN_PREFIX/bin $PACMAN_PREFIX/sbin"
            echo "set -gx GIT_EXEC_PATH $PACMAN_PREFIX/libexec/git-core"
            echo "set -gx GIT_TEMPLATE_DIR $PACMAN_PREFIX/share/git-core/templates"
        } > "$FISH_CONFIG"
    fi
    echo "   Appended $PACMAN_PREFIX/bin to $FISH_CONFIG"

    # Zsh & Bash
    for RC_FILE in "$HOME/.zshrc" "$HOME/.zprofile" "$HOME/.bashrc" "$HOME/.bash_profile"; do
        if [ -f "$RC_FILE" ] || [ "$RC_FILE" = "$HOME/.zshrc" ] || [ "$RC_FILE" = "$HOME/.bash_profile" ]; then
            touch "$RC_FILE"
            if ! grep -q "$PACMAN_PREFIX/bin" "$RC_FILE"; then
                {
                    echo ""
                    echo "# Pacman for macOS (Standard Priority in PATH)"
                    echo "export PATH=\"\$PATH:$PACMAN_PREFIX/bin:$PACMAN_PREFIX/sbin\""
                    echo "export GIT_EXEC_PATH=\"$PACMAN_PREFIX/libexec/git-core\""
                    echo "export GIT_TEMPLATE_DIR=\"$PACMAN_PREFIX/share/git-core/templates\""
                } >> "$RC_FILE"
                echo "   Appended $PACMAN_PREFIX/bin to $RC_FILE"
            fi
        fi
    done
else
    # Default: top priority (prepend)
    echo "-> Putting $PACMAN_PREFIX/bin at highest priority in PATH (prepended to PATH)..."

    # Fish shell (prepend & move to front of PATH)
    FISH_CONFIG="$HOME/.config/fish/config.fish"
    mkdir -p "$(dirname "$FISH_CONFIG")"
    if [ -f "$FISH_CONFIG" ]; then
        /usr/bin/grep -v "$PACMAN_PREFIX/bin" "$FISH_CONFIG" | /usr/bin/grep -v "# Pacman for macOS" > "${FISH_CONFIG}.tmp" || true
        {
            echo "# Pacman for macOS (Highest Priority in PATH)"
            echo "fish_add_path -g -p -m -P $PACMAN_PREFIX/bin $PACMAN_PREFIX/sbin"
            echo "set -gx GIT_EXEC_PATH $PACMAN_PREFIX/libexec/git-core"
            echo "set -gx GIT_TEMPLATE_DIR $PACMAN_PREFIX/share/git-core/templates"
            echo ""
            cat "${FISH_CONFIG}.tmp"
        } > "$FISH_CONFIG"
        rm -f "${FISH_CONFIG}.tmp"
    else
        {
            echo "# Pacman for macOS (Highest Priority in PATH)"
            echo "fish_add_path -g -p -m -P $PACMAN_PREFIX/bin $PACMAN_PREFIX/sbin"
            echo "set -gx GIT_EXEC_PATH $PACMAN_PREFIX/libexec/git-core"
            echo "set -gx GIT_TEMPLATE_DIR $PACMAN_PREFIX/share/git-core/templates"
        } > "$FISH_CONFIG"
    fi
    echo "   Prepended $PACMAN_PREFIX/bin to $FISH_CONFIG"

    # Zsh & Bash
    for RC_FILE in "$HOME/.zshrc" "$HOME/.zprofile" "$HOME/.bashrc" "$HOME/.bash_profile"; do
        if [ -f "$RC_FILE" ] || [ "$RC_FILE" = "$HOME/.zshrc" ] || [ "$RC_FILE" = "$HOME/.bash_profile" ]; then
            touch "$RC_FILE"
            if ! grep -q "$PACMAN_PREFIX/bin" "$RC_FILE"; then
                {
                    echo ""
                    echo "# Pacman for macOS (Highest Priority in PATH)"
                    echo "export PATH=\"$PACMAN_PREFIX/bin:$PACMAN_PREFIX/sbin:\$PATH\""
                    echo "export GIT_EXEC_PATH=\"$PACMAN_PREFIX/libexec/git-core\""
                    echo "export GIT_TEMPLATE_DIR=\"$PACMAN_PREFIX/share/git-core/templates\""
                } >> "$RC_FILE"
                echo "   Prepended $PACMAN_PREFIX/bin to $RC_FILE"
            fi
        fi
    done
fi

# -----------------------------------------------------------------------------
# 9. Initialize Keyring, Register Bootstrap Packages & Sync Databases
# -----------------------------------------------------------------------------
echo "-> Initializing pacman keyring..."
if [ ! -f "$PACMAN_PREFIX/etc/pacman.d/gnupg/trustdb.gpg" ]; then
    "$PACMAN_PREFIX/bin/pacman-key" --init
fi

PACKAGER_KEY_FILE="$PROJECT_DIR/configs/packager-key.asc"
if [ -f "$PACKAGER_KEY_FILE" ]; then
    "$PACMAN_PREFIX/bin/pacman-key" --add "$PACKAGER_KEY_FILE"
    PACKAGER_FPR="$("$PACMAN_PREFIX/bin/gpg" --homedir "$PACMAN_PREFIX/etc/pacman.d/gnupg" --show-keys --with-colons "$PACKAGER_KEY_FILE" 2>/dev/null | awk -F: '/^fpr:/ {print $10; exit}')"
    if [ -n "$PACKAGER_FPR" ]; then
        "$PACMAN_PREFIX/bin/pacman-key" --lsign-key "$PACKAGER_FPR"
    fi
fi

if [ "$BOOTSTRAP_MODE" = "prebuilt" ]; then
    echo "-> Registering ${#BOOTSTRAP_DEP_PKGS[@]} dependencies (--asdeps) + pacman in local ALPM database..."
    "$PACMAN_PREFIX/bin/pacman" -U --asdeps --overwrite "*" --noconfirm "${BOOTSTRAP_DEP_PKGS[@]}"
    "$PACMAN_PREFIX/bin/pacman" -U --asexplicit --overwrite "*" --noconfirm "$BOOTSTRAP_PACMAN_PKG"
    rm -f "$PACMAN_PREFIX/etc/pacman.conf.pacnew" \
          "$PACMAN_PREFIX/etc/makepkg.conf.pacnew" \
          "$PACMAN_PREFIX/etc/pacman.d/mirrorlist.pacnew"
    configure_makepkg_conf
else
    PACMAN_PKG="$(ls "$PROJECT_DIR/core/pacman-"[0-9]*"-$DARWIN_ARCH.pkg.tar.zst" 2>/dev/null | head -n1 || true)"
    if [ -n "$PACMAN_PKG" ] && [ -f "$PACMAN_PKG" ]; then
        echo "-> Registering pacman package into local ALPM database via pacman -U..."
        "$PACMAN_PREFIX/bin/pacman" -U "$PACMAN_PKG" --overwrite "*" --noconfirm
    fi
fi

if [ "${SKIP_INITIAL_SYNC:-0}" != "1" ]; then
    echo "-> Synchronizing package databases..."
    "$PACMAN_PREFIX/bin/pacman" -Sy
fi

echo ""
echo "========================================================"
echo "  Pacman v7.1.0 Installed Successfully!"
echo "  Binary      : $PACMAN_PREFIX/bin/pacman"
echo "  Config      : $PACMAN_PREFIX/etc/pacman.conf"
echo "  Architecture: $DARWIN_ARCH (Apple Silicon & Intel enabled)"
echo "========================================================"
