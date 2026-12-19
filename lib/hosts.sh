# shellcheck shell=bash
# Role -> host name lookup. Machine names are NOT stored in this repo: they live
# in the [hosts] section of ~/.tommyq/shared/hosts.toml, e.g.
#
#   [hosts]
#   router  = "my-router"
#   nas     = "my-nas"       # always-on server (NAS)
#   desktop = "my-desktop"   # main workstation
#
# Usage:   source "$REPO_DIR/common/hosts.sh"
#          DESKTOP_HOST="$(tommyq_host desktop)"
#
# Resolution: [hosts] <role> in shared/hosts.toml, else in config.toml (python/config.toml or the old flat file);
# TOMMYQ_CONFIG points to one explicit file instead. Else the same generic default tommyq-python uses.

_TOMMYQ_COMMON="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
# shellcheck source=config.sh
source "$_TOMMYQ_COMMON/config.sh"

tommyq_host() {
    local role="${1:-}" cfg val="" files=()
    case "$role" in
        router|nas|desktop) ;;
        *) echo "tommyq_host: unknown role '$role' (router|nas|desktop)" >&2; return 1 ;;
    esac
    if [[ -n "${TOMMYQ_CONFIG:-}" ]]; then
        files=("$TOMMYQ_CONFIG")
    else
        files=("$(tommyq_conf hosts.toml)" "$(tommyq_conf config.toml)")
    fi
    val="$(tommyq_toml_get hosts "$role" "${files[@]}")"
    if [[ -z "$val" ]]; then
        case "$role" in
            router)  val="router" ;;
            nas)     val="nas.local" ;;
            desktop) val="desktop.local" ;;
        esac
    fi
    printf '%s\n' "$val"
}
