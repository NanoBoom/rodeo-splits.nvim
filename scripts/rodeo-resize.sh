#!/bin/sh
# Pure POSIX /bin/sh resize helper for rodeo-splits.nvim.
# Zero external tool forks (no grep/sed/awk/head/tail/tr/jq).
#
# Usage: rodeo-resize.sh <left|down|up|right> [amount]

set -eu

dir="${1:?usage: rodeo-resize.sh <left|down|up|right> [amount]}"
amount="${2:-0.03}"
rodeo="${RODEO_BIN_PATH:-${HERDR_BIN_PATH:-rodeo}}"

case "$dir" in
  left)  key="alt+shift+left";  config_key="resize_key_left" ;;
  down)  key="alt+shift+down";  config_key="resize_key_down" ;;
  up)    key="alt+shift+up";    config_key="resize_key_up" ;;
  right) key="alt+shift+right"; config_key="resize_key_right" ;;
  *) echo "rodeo-resize.sh: unknown direction: $dir" >&2; exit 2 ;;
esac

trim() {
  _t=$1
  while :; do
    case "$_t" in
      " "*|"	"*|""*) _t=${_t#?} ;;
      *) break ;;
    esac
  done
  while :; do
    case "$_t" in
      *" "|*"	"|*"") _t=${_t%?} ;;
      *) break ;;
    esac
  done
  REPLY=$_t
}

compact_json() {
  set -f
  _old_ifs=$IFS
  IFS=" 	
"
  _out=""
  for _tok in $1; do
    _out="${_out}${_tok}"
  done
  IFS=$_old_ifs
  set +f
  REPLY=$_out
}

is_vim_proc() {
  _json=$1
  case "$_json" in
    *'"foreground_processes":['*)
      _fg=${_json#*'"foreground_processes":['}
      _fg=${_fg%%']}'*}
      ;;
    *) return 1 ;;
  esac
  while :; do
    case "$_fg" in
      *'"name":"'*)
        _rest=${_fg#*'"name":"'}
        _name=${_rest%%'"'*}
        _fg=${_rest#*'"'}
        case "$_name" in
          [vV][iI][mM]|[nN][vV][iI][mM]|[vV][iI]|[gG][vV][iI][mM]|[vV][iI][eE][wW]|[gG][vV][iI][eE][wW]|[lL][vV][iI][mM]|[vV][iI][mM][xX]|[nN][vV][iI][mM][xX]|[vV][iI][mM][dD][iI][fF][fF]|[nN][vV][iI][mM][dD][iI][fF][fF]|[gG][vV][iI][mM][dD][iI][fF][fF])
            return 0
            ;;
        esac
        ;;
      *) return 1 ;;
    esac
  done
}

extract_pane_id() {
  case "$1" in
    *'"pane_id":"'*)
      _r=${1#*'"pane_id":"'}
      REPLY=${_r%%'"'*}
      return 0
      ;;
  esac
  REPLY=""
  return 1
}

config_path="${RODEO_SPLITS_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/rodeo/rodeo-splits.conf}"
if [ -r "$config_path" ]; then
  while IFS= read -r _line || [ -n "$_line" ]; do
    trim "$_line"
    _line=$REPLY
    case "$_line" in
      ""|"#"*) continue ;;
      *"="*)
        _k=${_line%%=*}
        _v=${_line#*=}
        _v=${_v%%#*}
        trim "$_k"; _k=$REPLY
        trim "$_v"; _v=$REPLY
        if [ "$_k" = "$config_key" ] && [ -n "$_v" ]; then
          key=$_v
        fi
        ;;
    esac
  done < "$config_path"
fi

is_vim=0
pane_id=""
if pane_info=$("$rodeo" pane process-info --current 2>/dev/null); then
  compact_json "$pane_info"
  cinfo=$REPLY
  if is_vim_proc "$cinfo"; then
    if extract_pane_id "$cinfo"; then
      pane_id=$REPLY
    else
      if cur_out=$("$rodeo" pane current --current 2>/dev/null); then
        compact_json "$cur_out"
        extract_pane_id "$REPLY" && pane_id=$REPLY
      fi
    fi
    if [ -n "$pane_id" ]; then
      is_vim=1
    fi
  fi
fi

if [ "$is_vim" -eq 1 ]; then
  exec "$rodeo" pane send-keys "$pane_id" "$key"
else
  exec "$rodeo" pane resize --direction "$dir" --amount "$amount" --current
fi
