#!/usr/bin/env bash
# updater.sh - Um script para atualizar o sistema e os pacotes instalados

set -Eeuo pipefail

readonly SCRIPT_NAME="${0##*/}"

DRY_RUN=0

readonly LOCK_FILE="${XDG_RUNTIME_DIR:-/tmp}/updater.lock"
readonly APT_OPTS=(-o DPkg::Lock::Timeout=60)

STEPS=()
declare -A RESULT=()

# --- Mensagens ---

info() { printf '[info] %s\n' "$*"; }
ok() { printf '[ok] %s\n' "$*"; }
warn() { printf '[aviso] %s\n' "$*"; }
err() { printf '[erro] %s\n' "$*" >&2; }

die() {
    err "$*"
    exit 1
}

usage() {
cat <<EOF
Uso: $SCRIPT_NAME [opções]

Atualiza o Ubuntu (APT, Snap e Flatpak) em uma única execução.

Opções:
    --simulate  mostra o que seria feito, sem alterar o sistema
    -h, --help  mostra esta mensagem
EOF
}

# -- Helpers ---

# Executa um comando ou exibe em modo de simulação
run() {
    if (( DRY_RUN )); then
        info "simulação: $*"
        return 0
    fi
    "$@"
}

# Faz uma pergunta do tipo sim/não. O padrão é "não", inclusive quando não há um terminal
confirm() {
    local answer
    read -r -p "$1 [s/N] " answer || return 1
    [[ "$answer" =~ ^[sS]$ ]]
}

# Registra o status final de uma etapa: ok, ignorado ou falha
record() {
    STEPS+=("$1")
    RESULT["$1"]="$2"
}

# Exito se pelo menos uma etapa falhou
any_failed() {
    local step
    for step in "${STEPS[@]}"; do
        [[ "${RESULT[$step]}" == "failed" ]] && return 0
    done
    return 1
}

# --- Tratamento de erros ---

trap 'err "falha inesperada (linha $LINENO)"' ERR
trap 'err "interrompido pelo usuário"; exit 130' INT TERM

# --- Argumentos ---

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --simulate)
                DRY_RUN=1
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                err "argumento desconhecido: $1"
                usage >&2
                exit 2
                ;;
        esac
        shift
    done
}

# --- Verificações iniciais ---

check_not_root() {
    if [[ $EUID -eq 0 ]]; then
        die "não execute como root, o script usa sudo quando necessário"
    fi
}

check_ubuntu() {
    [[ -r /etc/os-release ]] || die "não foi possível ler /etc/os-release"

    local id version
    # shellcheck disable=SC1091
    id="$(. /etc/os-release && printf '%s' "${ID:-}")"
    # shellcheck disable=SC1091
    version="$(. /etc/os-release && printf '%s' "${VERSION_ID:-}")"

    [[ "$id" == "ubuntu" ]] || die "sistema não suportado: ${id:-desconhecido} (apenas Ubuntu)"
    info "sistema: Ubuntu ${version:-desconhecido}"
}

check_sudo() {
    if (( DRY_RUN )); then
        return 0
    fi

    info "solicitando permissão de administrador"
    sudo -v || die "não foi possível obter permissão de administrador"
}

acquire_lock() {
    exec 9>"$LOCK_FILE" || die "não foi possível criar o arquivo de lock: $LOCK_FILE"
    flock -n 9 || die "outra instância do script já está em execução"
}

# --- APT ---

# Realiza uma atualização (full-upgrade) apenas quando é seguro, ou quando o usuário confirma as remoções.
upgrade_held_packages() {
    if (( DRY_RUN )); then
        info "simulação: verificaria pacotes retidos com apt-get -s full-upgrade"
        return 0
    fi

    local sim
    local -a installs removals
    sim="$(apt-get -s full-upgrade)" || return 1
    mapfile -t installs < <(awk '/^Inst /{print $2}' <<<"$sim")
    mapfile -t removals < <(awk '/^Remv /{print $2}' <<<"$sim")

    if (( ${#installs[@]} == 0 && ${#removals[@]} == 0 )); then
        ok "apt: nenhum pacote pendente"
        return 0
    fi

    if (( ${#removals[@]} > 0 )); then
        info "apt: o full-upgrade instalaria ou atualizaria:"
        printf '  %s\n' "${installs[@]}"
    fi

    if (( ${#removals[@]} > 0 )); then
        warn "apt: o full-upgrade REMOVERIA:"
        printf '  %s\n' "${removals[@]}" >&2
        if ! confirm "apt: aplicar o full-upgrade com essas remoções?"; then
            warn "apt: full-upgrade não aplicado"
            return 0
        fi
    fi

    run sudo apt-get "${APT_OPTS[@]}" -y full-upgrade || return 1
}

update_apt() {
    info "apt: atualizando a lista de pacotes"
    run sudo apt-get "${APT_OPTS[@]}" update || return 1

    info "apt: verificando dependências"
    run sudo apt-get "${APT_OPTS[@]}" check || return 1

    info "apt: atualizando os pacotes instalados"
    run sudo apt-get "${APT_OPTS[@]}" -y upgrade || return 1

    upgrade_held_packages || return 1
}

update_snap() {
    if ! command -v snap >/dev/null 2>&1; then
        warn "snap: não instalado, ignorando"
        record snap skipped
        return 0
    fi

    if (( DRY_RUN )); then
        info "simulação: atualizações snap disponíveis:"
        snap refresh --list || warn "snap: não foi possível listar as atualizações"
        record snap ok
        return 0
    fi

    info "snap: atualizando os aplicativos"
    if sudo snap refresh; then
        ok "snap concluído"
        record snap ok
    else
        err "snap: falha na atualização"
        record snap failed
    fi
}

# --- Main ---

main() {
    parse_args "$@"
    check_not_root
    check_ubuntu

    if (( DRY_RUN )); then
        info "modo simulação: nenhuma alteração será feita"
    fi

    check_sudo
    acquire_lock

    update_apt || die "falha no apt; nenhuma outra etapa foi executada"
    ok "apt concluído"

    update_snap

    if any_failed; then
        die "concluído com falhas"
    fi

    ok "atualização concluída"
}

main "$@"
