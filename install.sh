#!/bin/bash
# CallSell Discador - discador + módulos Issabel 5 (campaign_out, tabulação, reciclar).
#
#   curl -fsSL https://raw.githubusercontent.com/${CALLSELL_GITHUB:-Gabrielvix/callsell-discador}/main/install.sh | bash -s -- [opções]
#
# Opções:
#   --check               Só verifica e mostra o que seria feito (não altera nada)
#   --reiniciar           Reinicia o issabeldialer (e o MariaDB se o .cnf mudou) ao final.
#                         ATENÇÃO: reiniciar o discador desloga os agentes. Use fora do expediente.
#   --sem-mariadb-cnf     Não instala o tuning do MariaDB
#   --com-modulos         Instala campaign_out + agent_console (tabulação) + reciclar
#   --all                 Discador (patches/SQL) + módulos (--com-modulos)
#   --with-cron           Com --com-modulos/--all: cron do agent guard
#   --with-amd            Com --com-modulos/--all: dialplan [campaign-amd]
#   --so-modulos          Só módulos (não aplica patches do discador)
#   --rollback DIR        Restaura o backup DIR (/var/backups/callsell-discador/<data>)
#   -h, --help            Ajuda
set -euo pipefail

CALLSELL_VERSION="1.4.0"
CALLSELL_GITHUB="${CALLSELL_GITHUB:-Gabrielvix/callsell-discador}"
CALLSELL_REF="${CALLSELL_REF:-main}"
UPSTREAM_URL="https://github.com/ISSABELPBX/callcenter-issabel5.git"
UPSTREAM_COMMIT="7b1b772"
DIALER_DIR="${DIALER_DIR:-/opt/issabel/dialer}"
BACKUP_ROOT="/var/backups/callsell-discador"
CNF_DEST="/etc/my.cnf.d/99-callsell.cnf"

MODE="apply"; RESTART=false; WITH_CNF=true; ROLLBACK_DIR=""
CNF_CHANGED=false
WITH_MODULES=false; ONLY_MODULES=false
MOD_CRON=false; MOD_AMD=false

log()  { echo -e "\033[1;32m[callsell]\033[0m $*"; }
warn() { echo -e "\033[1;33m[callsell] AVISO:\033[0m $*" >&2; }
die()  { echo -e "\033[1;31m[callsell] ERRO:\033[0m $*" >&2; exit 1; }

usage() {
    cat <<EOF
CallSell Discador $CALLSELL_VERSION
Uso: install.sh [opções]
  --check            só verifica, não altera nada
  --reiniciar        reinicia issabeldialer (e MariaDB se o .cnf mudou); desloga agentes
  --sem-mariadb-cnf  não instala o tuning do MariaDB
  --com-modulos      campaign_out + agent_console (tabulação) + reciclar
  --all              discador + módulos (recomendado em servidor novo)
  --so-modulos       só módulos WWW (sem patches do discador)
  --with-cron        + cron agent guard (com módulos)
  --with-amd         + dialplan [campaign-amd] (com módulos)
  --rollback DIR     restaura um backup de $BACKUP_ROOT
EOF
}

parse_args() {
    while [ $# -gt 0 ]; do
        case "$1" in
            --check) MODE="check" ;;
            --reiniciar) RESTART=true ;;
            --sem-mariadb-cnf) WITH_CNF=false ;;
            --com-modulos) WITH_MODULES=true ;;
            --all) WITH_MODULES=true ;;
            --so-modulos) ONLY_MODULES=true; WITH_MODULES=true ;;
            --with-cron) MOD_CRON=true ;;
            --with-amd) MOD_AMD=true ;;
            --rollback) MODE="rollback"; ROLLBACK_DIR="${2:-}"; shift ;;
            -h|--help) usage; exit 0 ;;
            *) die "opção desconhecida: $1" ;;
        esac
        shift
    done
}

# Diretório do pacote: o checkout local, ou um download do GitHub quando executado via curl | bash.
resolve_pkg_dir() {
    local self="${BASH_SOURCE[0]:-}"
    if [ -n "$self" ] && [ -f "$self" ]; then
        local dir; dir="$(cd "$(dirname "$self")" && pwd)"
        if ls "$dir"/patches/dialer/*.patch >/dev/null 2>&1 || [ -d "$dir/modules/campaign_out" ]; then
            PKG_DIR="$dir"
            return
        fi
    fi
    PKG_DIR="/usr/src/callsell-discador"
    log "Baixando pacote ${CALLSELL_GITHUB}@${CALLSELL_REF} em ${PKG_DIR}"
    command -v git >/dev/null || dnf -y install git
    rm -rf "$PKG_DIR"
    git clone -q --depth 1 -b "$CALLSELL_REF" "https://github.com/${CALLSELL_GITHUB}.git" "$PKG_DIR"
}

install_modules() {
    $WITH_MODULES || return 0
    local args=()
    [ "$MODE" = "check" ] && args+=(--check)
    $MOD_CRON && args+=(--with-cron)
    $MOD_AMD && args+=(--with-amd)
    [ -x "$PKG_DIR/scripts/install-modules.sh" ] || chmod +x "$PKG_DIR/scripts/install-modules.sh"
    log "Instalando módulos CallSell (campaign_out / agent_console / reciclar)..."
    bash "$PKG_DIR/scripts/install-modules.sh" "${args[@]+"${args[@]}"}"
}

preflight() {
    [ "$(id -u)" -eq 0 ] || die "execute como root"
    grep -q "release 8" /etc/redhat-release 2>/dev/null || warn "testado apenas em Rocky/Alma 8"
    rpm -q issabel-framework >/dev/null 2>&1 || die "Issabel 5 não encontrado"
    for c in patch php mysql systemctl; do command -v "$c" >/dev/null || die "comando ausente: $c"; done
    MYSQL_ROOT_PWD="$(sed -n 's/^mysqlrootpwd=//p' /etc/issabel.conf 2>/dev/null || true)"
    [ -n "$MYSQL_ROOT_PWD" ] || die "mysqlrootpwd não encontrado em /etc/issabel.conf"
    MYCNF="$(mktemp)"; chmod 600 "$MYCNF"
    printf '[client]\nuser=root\npassword=%s\n' "$MYSQL_ROOT_PWD" > "$MYCNF"
    trap 'rm -f "$MYCNF"' EXIT
}

sql() { mysql --defaults-extra-file="$MYCNF" "$@"; }

install_base_dialer() {
    if [ -f "$DIALER_DIR/CampaignProcess.class.php" ]; then
        log "Discador base encontrado em $DIALER_DIR"
        return
    fi
    [ "$MODE" = "check" ] && { log "[check] instalaria callcenter-issabel5 @ $UPSTREAM_COMMIT"; return; }
    log "Instalando callcenter-issabel5 @ $UPSTREAM_COMMIT"
    command -v git >/dev/null || dnf -y install git
    rm -rf /usr/src/callcenter-issabel5
    git clone -q "$UPSTREAM_URL" /usr/src/callcenter-issabel5
    git -C /usr/src/callcenter-issabel5 checkout -q "$UPSTREAM_COMMIT"
    bash /usr/src/callcenter-issabel5/build/5.0/install-issabel-callcenter.sh --local
}

backup() {
    BACKUP_DIR="$BACKUP_ROOT/$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$BACKUP_DIR"
    tar -C "$(dirname "$DIALER_DIR")" -czf "$BACKUP_DIR/dialer.tgz" \
        --exclude='dialerd.log*' --exclude='dialerd.pid' "$(basename "$DIALER_DIR")"
    if [ -f "$CNF_DEST" ]; then cp -a "$CNF_DEST" "$BACKUP_DIR/"; fi
    mysqldump --defaults-extra-file="$MYCNF" --no-data call_center > "$BACKUP_DIR/call_center-schema.sql"
    log "Backup em $BACKUP_DIR"
}

# Código já contém o patch (aplicado à mão antes do registro em .callsell-patches).
patch_already_in_tree() {
    local name="$1"
    case "$name" in
        0008-callsell-overcommit-agressivo-asr-zero.patch)
            grep -q 'ASR=0' "$DIALER_DIR/CampaignProcess.class.php" 2>/dev/null
            ;;
        *)
            return 1
            ;;
    esac
}

# Os patches formam uma série (cada um depende dos anteriores). A série pendente é
# aplicada e validada numa cópia temporária; só depois toca o diretório real.
apply_patches() {
    local state="$DIALER_DIR/.callsell-patches" p name pending=()
    for p in "$PKG_DIR"/patches/dialer/*.patch; do
        name="$(basename "$p")"
        if grep -qxF "$name" "$state" 2>/dev/null; then
            log "patch já aplicado: $name"
            continue
        fi
        if patch_already_in_tree "$name"; then
            if [ "$MODE" != "check" ]; then
                echo "$name" >> "$state"
            fi
            log "patch já presente no código, registrado: $name"
            continue
        fi
        pending+=("$p")
    done
    [ ${#pending[@]} -eq 0 ] && { log "nenhum patch pendente"; return; }

    local stage; stage="$(mktemp -d)"
    tar -C "$DIALER_DIR" --exclude='dialerd.log*' -cf - . | tar -C "$stage" -xf -
    for p in "${pending[@]}"; do
        patch -d "$stage" -p1 -s -f --no-backup-if-mismatch < "$p" >/dev/null \
            || { rm -rf "$stage"; die "patch não aplica: $(basename "$p") (discador difere do upstream $UPSTREAM_COMMIT)"; }
    done
    local f
    for f in "$stage"/*.php; do
        php -l "$f" >/dev/null || { rm -rf "$stage"; die "erro de sintaxe após patches: $(basename "$f")"; }
    done
    rm -rf "$stage"

    if [ "$MODE" = "check" ]; then
        for p in "${pending[@]}"; do log "[check] aplicaria $(basename "$p") (validado em cópia)"; done
        return
    fi
    for p in "${pending[@]}"; do
        patch -d "$DIALER_DIR" -p1 -s --no-backup-if-mismatch < "$p"
        basename "$p" >> "$state"
        log "aplicado: $(basename "$p")"
    done
    chown -R asterisk:asterisk "$DIALER_DIR"
    echo "$CALLSELL_VERSION" > "$DIALER_DIR/.callsell-version"
}

apply_sql() {
    local s
    for s in "$PKG_DIR"/sql/*.sql; do
        if [ "$MODE" = "check" ]; then log "[check] executaria $(basename "$s")"; continue; fi
        log "SQL: $(basename "$s")"
        sql < "$s" >/dev/null
    done
}

apply_mariadb_cnf() {
    $WITH_CNF || return 0
    local src="$PKG_DIR/conf/mariadb/99-callsell.cnf"
    cmp -s "$src" "$CNF_DEST" 2>/dev/null && { log "tuning do MariaDB já instalado"; return; }
    if [ "$MODE" = "check" ]; then log "[check] instalaria $CNF_DEST"; return; fi
    install -m 0644 "$src" "$CNF_DEST"
    install -m 0644 "$PKG_DIR/conf/logrotate/callsell-mariadb-slow" /etc/logrotate.d/callsell-mariadb-slow
    touch /var/log/mariadb/slow.log && chown mysql:mysql /var/log/mariadb/slow.log
    CNF_CHANGED=true
    log "tuning do MariaDB instalado em $CNF_DEST"
}

# Retenção da CEL: script e cron sempre atualizados; a configuração local nunca é sobrescrita.
apply_cel_retencao() {
    if [ "$MODE" = "check" ]; then log "[check] instalaria a retenção da CEL (cron diário 03:30)"; return; fi
    install -m 0755 "$PKG_DIR/bin/callsell-cel-retencao" /usr/local/sbin/callsell-cel-retencao
    install -m 0644 "$PKG_DIR/conf/cron/callsell-cel-retencao" /etc/cron.d/callsell-cel-retencao
    if [ ! -f /etc/callsell/cel-retencao.conf ]; then
        install -D -m 0644 "$PKG_DIR/conf/callsell/cel-retencao.conf" /etc/callsell/cel-retencao.conf
    fi
    log "retenção da CEL: $(sed -n 's/^DIAS=//p' /etc/callsell/cel-retencao.conf) dias (/etc/callsell/cel-retencao.conf)"
}

# Issabel: destino de congestionamento da rota de saída gravava vazio
# porque page.routing.php lia $_REQUEST[$goto.'0'] e o drawselects já inclui o 0 no nome.
fix_outbound_congestion() {
    local f="${WWW_ROOT:-/var/www/html}/admin/modules/core/page.routing.php"
    [ -f "$f" ] || { warn "page.routing.php não encontrado — pulando correção de congestionamento"; return; }
    if grep -qF 'isset($_REQUEST[$goto])' "$f"; then
        log "destino de congestionamento já corrigido"
        return
    fi
    if ! grep -qF "\$dest = \$goto ? \$_REQUEST[\$goto . '0'] : '';" "$f"; then
        warn "page.routing.php sem o trecho esperado — congestionamento não alterado"
        return
    fi
    if [ "$MODE" = "check" ]; then
        log "[check] corrigiria destino de congestionamento em page.routing.php"
        return
    fi
    python3 - "$f" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = "$dest = $goto ? $_REQUEST[$goto . '0'] : '';"
new = (
    "$dest = ($goto !== '' && isset($_REQUEST[$goto]))\n"
    "    ? $_REQUEST[$goto]\n"
    "    : (($goto !== '' && isset($_REQUEST[$goto . '0'])) ? $_REQUEST[$goto . '0'] : '');"
)
if old not in text:
    sys.exit(2)
path.write_text(text.replace(old, new, 1))
PY
    log "destino de congestionamento corrigido em $f"
}

# trunkbalance vazio executa um PHP em toda saída e satura CPU. Só desliga se não houver regra.
disable_empty_trunkbalance() {
    local enabled count
    enabled="$(sql -N asterisk -e "SELECT enabled FROM modules WHERE modulename='trunkbalance'" 2>/dev/null || true)"
    if [ -z "${enabled:-}" ]; then
        log "trunkbalance não instalado"
        return
    fi
    count="$(sql -N asterisk -e "SELECT COUNT(*) FROM trunkbalance" 2>/dev/null || true)"
    if [ -z "${count:-}" ]; then
        warn "não foi possível ler asterisk.trunkbalance — módulo mantido"
        return
    fi
    if [ "$count" != "0" ]; then
        log "trunkbalance com $count regra(s) — mantido ativo"
        return
    fi
    if [ "$enabled" = "0" ]; then
        log "trunkbalance já desativado (sem regras)"
        return
    fi
    if [ "$MODE" = "check" ]; then
        log "[check] desativaria trunkbalance (habilitado e sem regras)"
        return
    fi
    [ -x /var/lib/asterisk/bin/module_admin ] || { warn "module_admin ausente — trunkbalance não desativado"; return; }
    log "Desativando trunkbalance vazio"
    /var/lib/asterisk/bin/module_admin disable trunkbalance
    if [ -x /var/lib/asterisk/bin/retrieve_conf ]; then
        /var/lib/asterisk/bin/retrieve_conf >/dev/null
    fi
    if command -v asterisk >/dev/null; then
        asterisk -rx "dialplan reload" >/dev/null || warn "dialplan reload falhou após desativar trunkbalance"
    fi
    log "trunkbalance desativado"
}

apply_platform_fixes() {
    fix_outbound_congestion
    disable_empty_trunkbalance
}

restart_services() {
    [ "$MODE" = "check" ] && return
    if ! $RESTART; then
        warn "serviços NÃO reiniciados. Fora do expediente, execute:"
        $CNF_CHANGED && warn "  systemctl restart mariadb   (reinicia também o issabeldialer)"
        warn "  systemctl restart issabeldialer"
        return
    fi
    if $CNF_CHANGED; then
        log "reiniciando MariaDB"
        systemctl restart mariadb
    fi
    log "reiniciando issabeldialer"
    systemctl restart issabeldialer
    sleep 5
    systemctl is-active --quiet issabeldialer || die "issabeldialer não subiu; veja journalctl -u issabeldialer"
}

restore_dialer() {
    local dir="$1"
    tar -C "$(dirname "$DIALER_DIR")" -xzf "$dir/dialer.tgz"
    chown -R asterisk:asterisk "$DIALER_DIR"
}

rollback() {
    [ -f "$ROLLBACK_DIR/dialer.tgz" ] || die "backup inválido: $ROLLBACK_DIR"
    restore_dialer "$ROLLBACK_DIR"
    if [ -f "$ROLLBACK_DIR/99-callsell.cnf" ]; then cp -a "$ROLLBACK_DIR/99-callsell.cnf" "$CNF_DEST"; else rm -f "$CNF_DEST"; fi
    log "rollback do código e do .cnf concluído (índices SQL mantidos: são inofensivos)"
    CNF_CHANGED=true
    restart_services
}

main() {
    parse_args "$@"
    preflight
    if [ "$MODE" = "rollback" ]; then rollback; exit 0; fi
    resolve_pkg_dir
    log "CallSell Discador $CALLSELL_VERSION (modo: $MODE)"

    if $ONLY_MODULES; then
        install_modules
        apply_platform_fixes
        log "concluído (somente módulos)"
        exit 0
    fi

    install_base_dialer
    [ "$MODE" = "apply" ] && backup
    apply_patches
    apply_sql
    apply_mariadb_cnf
    apply_cel_retencao
    install_modules
    apply_platform_fixes
    restart_services
    log "concluído"
}

if [ "${BASH_SOURCE[0]:-$0}" = "$0" ]; then main "$@"; fi
