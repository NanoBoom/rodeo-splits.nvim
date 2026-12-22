#!/bin/sh
# Pure POSIX /bin/sh navigation helper for rodeo-splits.nvim.
# Zero external tool forks (no grep/sed/awk/head/tail/tr/jq).
#
# Usage: rodeo-nav.sh <left|down|up|right>

set -eu

dir="${1:?usage: rodeo-nav.sh <left|down|up|right>}"
rodeo="${RODEO_BIN_PATH:-${HERDR_BIN_PATH:-rodeo}}"

case "$dir" in
  left)  key="ctrl+h"; config_key="nav_key_left";  opp="right" ;;
  down)  key="ctrl+j"; config_key="nav_key_down";  opp="up" ;;
  up)    key="ctrl+k"; config_key="nav_key_up";    opp="down" ;;
  right) key="ctrl+l"; config_key="nav_key_right"; opp="left" ;;
  *) echo "rodeo-nav.sh: unknown direction: $dir" >&2; exit 2 ;;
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

extract_num() {
  _src=$1
  _field=$2
  case "$_src" in
    *"\"$_field\":"*)
      _nr=${_src#*"\"$_field\":"}
      _num=${_nr%%[!0-9]*}
      if [ -n "$_num" ]; then
        REPLY=$_num
        return 0
      fi
      ;;
  esac
  REPLY=""
  return 1
}

# Find the farthest pane on the opposite side of $dir for exact 3+ pane wrap.
find_wrap_pane() {
  _c=$1
  _d=$2
  extract_pane_id "$_c" || { REPLY=""; return 1; }
  _cur_id=$REPLY
  case "$_c" in
    *'"panes":['*)
      _panes=${_c#*'"panes":['}
      _panes=${_panes%%']}'*}
      ;;
    *) REPLY=""; return 1 ;;
  esac

  _cur_x=""; _cur_y=""; _cur_w=""; _cur_h=""
  _scan=$_panes
  while :; do
    case "$_scan" in
      *'"pane_id":"'*)
        _r=${_scan#*'"pane_id":"'}
        _id=${_r%%'"'*}
        _obj=${_r%%'}},{'*}
        _scan=${_r#*'}},{'}
        if [ "$_id" = "$_cur_id" ]; then
          extract_num "$_obj" x && _cur_x=$REPLY
          extract_num "$_obj" y && _cur_y=$REPLY
          extract_num "$_obj" width && _cur_w=$REPLY
          extract_num "$_obj" height && _cur_h=$REPLY
          break
        fi
        case "$_r" in *'}},{'*) ;; *) break ;; esac
        ;;
      *) break ;;
    esac
  done
  [ -n "$_cur_x" ] && [ -n "$_cur_y" ] && [ -n "$_cur_w" ] && [ -n "$_cur_h" ] || { REPLY=""; return 1; }

  _cur_x2=$((_cur_x + _cur_w))
  _cur_y2=$((_cur_y + _cur_h))
  _is_horiz=0
  _want_max=0
  case "$_d" in
    left)  _is_horiz=1; _want_max=1 ;;
    right) _is_horiz=1; _want_max=0 ;;
    up)    _is_horiz=0; _want_max=1 ;;
    down)  _is_horiz=0; _want_max=0 ;;
  esac

  _best_id=""
  _best_ov=0
  _best_coord=0
  _scan=$_panes
  while :; do
    case "$_scan" in
      *'"pane_id":"'*)
        _r=${_scan#*'"pane_id":"'}
        _id=${_r%%'"'*}
        _obj=${_r%%'}},{'*}
        if [ "$_id" != "$_cur_id" ]; then
          _px=""; _py=""; _pw=""; _ph=""
          extract_num "$_obj" x && _px=$REPLY
          extract_num "$_obj" y && _py=$REPLY
          extract_num "$_obj" width && _pw=$REPLY
          extract_num "$_obj" height && _ph=$REPLY
          if [ -n "$_px" ] && [ -n "$_py" ] && [ -n "$_pw" ] && [ -n "$_ph" ]; then
            _ov=0
            if [ "$_is_horiz" -eq 1 ]; then
              _py2=$((_py + _ph))
              if [ "$_cur_y" -lt "$_py2" ] && [ "$_py" -lt "$_cur_y2" ]; then _ov=1; fi
              _coord=$_px
            else
              _px2=$((_px + _pw))
              if [ "$_cur_x" -lt "$_px2" ] && [ "$_px" -lt "$_cur_x2" ]; then _ov=1; fi
              _coord=$_py
            fi
            _better=0
            if [ -z "$_best_id" ]; then
              _better=1
            elif [ "$_ov" -eq 1 ] && [ "$_best_ov" -eq 0 ]; then
              _better=1
            elif [ "$_ov" -eq "$_best_ov" ]; then
              if [ "$_want_max" -eq 1 ]; then
                [ "$_coord" -gt "$_best_coord" ] && _better=1
              else
                [ "$_coord" -lt "$_best_coord" ] && _better=1
              fi
            fi
            if [ "$_better" -eq 1 ]; then
              _best_id=$_id
              _best_ov=$_ov
              _best_coord=$_coord
            fi
          fi
        fi
        case "$_r" in *'}},{'*) _scan=${_r#*'}},{'} ;; *) break ;; esac
        ;;
      *) break ;;
    esac
  done

  if [ -n "$_best_id" ]; then
    REPLY=$_best_id
    return 0
  fi
  REPLY=""
  return 1
}

# Read shared config without spawning external commands.
unzoom=1
nav_at_edge=wrap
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
        elif [ "$_k" = "unzoom_on_nav" ]; then
          if [ "$_v" = "false" ]; then unzoom=0; else unzoom=1; fi
        elif [ "$_k" = "nav_at_edge" ]; then
          if [ "$_v" = "stop" ]; then nav_at_edge=stop; else nav_at_edge=wrap; fi
        fi
        ;;
    esac
  done < "$config_path"
fi

# 1. Foreground vim/nvim -> forward key chord into PTY.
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
fi

# 2. Non-vim pane -> unzoom if needed, then focus/wrap/stop.
edges_out=$("$rodeo" pane edges --current 2>/dev/null || true)
compact_json "$edges_out"
cedges=$REPLY

edges_trusted=1
case "$cedges" in
  *'"zoomed":true'*)
    if [ "$unzoom" -eq 1 ]; then
      "$rodeo" pane zoom --off --current 2>/dev/null || true
      edges_out=$("$rodeo" pane edges --current 2>/dev/null || true)
      compact_json "$edges_out"
      cedges=$REPLY
    else
      edges_trusted=0
    fi
    ;;
esac

if [ "$edges_trusted" -eq 1 ]; then
  case "$cedges" in
    *"\"$dir\":true"*)
      if [ "$nav_at_edge" = "stop" ]; then
        exit 0
      fi
      if find_wrap_pane "$cedges" "$dir"; then
        exec "$rodeo" pane focus --pane "$REPLY"
      fi
      exec "$rodeo" pane focus --direction "$opp" --current
      ;;
  esac
fi

exec "$rodeo" pane focus --direction "$dir" --current
