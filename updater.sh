#!/usr/bin/env bash
# updater.sh - Um script para atualizar o sistema e os pacotes instalados

set -Eeuo pipefail

readonly SCRIPT_NAME="${0##*/}"

DRY_RUN=0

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

# --- Main ---

main() {
    parse_args "$@"
    check_not_root
    check_ubuntu

    if (( DRY_RUN )); then
        info "modo simulação: nenhuma alteração será feita"
    fi

    ok "verificações iniciais concluídas"
}

main "$@"
