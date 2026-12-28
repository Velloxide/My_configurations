#!/usr/bin/env bash
# ~/.config/tmux/wave.sh
DELAY=0.1
PIDF="${XDG_RUNTIME_DIR:-/tmp}/tmux-wave-$(id -u).pid"

if [ -f "$PIDF" ]; then
	old=$(cat "$PIDF" 2>/dev/null)
	if [ -n "$old" ] && [ "$old" != "$$" ] && grep -q wave.sh "/proc/$old/cmdline" 2>/dev/null; then
		kill "$old" 2>/dev/null
		sleep 0.2
	fi
fi
echo $$ >"$PIDF"
trap 'rm -f "$PIDF"; exit 0' EXIT INT TERM

read -r -d '' AWK <<'AWKEOF'
function seg(x0, w, dir, seed,    x, X, k, p, d, bk, b, hot, base, t, lv, idx, h, out, last, P) {
  P = W + 80
  out = "#[bg=#1f2335 nobold]"
  last = -1
  for (x = 0; x < w; x++) {
    X = x0 + x
    b = 0; hot = 0
    for (k = 0; k < 2; k++) {
      if (dir > 0) p = ((f * 2.0 + k * P / 2) % P) - 40
      else         p = (W + 40) - ((f * 1.6 + 100 + k * P / 2) % P)
      d = (X - p) * dir
      if (d >= 0) bk = exp(-d / 1.8); else bk = exp(d / 15)
      if (bk > b) b = bk
      if (d >= -1 && d < 6) hot = 1
    }
    base = 0.12 + 0.06 * sin(X / 7 + f / 9)
    t = base + b * (1 - base)
    lv = int(t * 8 + 0.5)
    if (lv > 8) lv = 8
    if (lv != last) { out = out "#[fg=" col[lv] "]"; last = lv }
    if (X % 2 == 0) {
      idx = int(X / 2) + int(f / 3) + seed * 977 + 1000000
      if (hot) idx = idx + f * 131
      h = sin(idx * 12.9898) * 43758.5453
      if (h < 0) h = -h
      out = out ((h - int(h)) >= 0.5 ? 1 : 0)
    } else out = out " "
  }
  return out
}
BEGIN {
  col[0] = "#2c3250"; col[1] = "#3b4261"; col[2] = "#44527f"
  col[3] = "#4a6aa8"; col[4] = "#5a82d0"; col[5] = "#7aa2f7"
  col[6] = "#7ab9f9"; col[7] = "#7dcfff"; col[8] = "#c0caf5"
  print seg(x1, w1, 1, 1)
  print seg(0,  w2, -1, 2)
  print seg(x3, w3, -1, 3)
}
AWKEOF

stats() {
	tmux has-session 2>/dev/null || exit 0
	local info rest TW n a b c z
	info=$(tmux list-clients -F '#{client_width}|#{client_session}|#{pane_current_path}' 2>/dev/null | head -n 1)
	[ -z "$info" ] && return 1
	CW=${info%%|*}
	rest=${info#*|}
	SESS=${rest%%|*}
	PANE=${rest#*|}

	read -r LOAD _ </proc/loadavg
	RAM=$(free -h | awk '/^Mem/{print $3}')
	DISK=$(df -h --output=used,size,pcent ~ | tail -n 1 | sed -E 's/^ +//; s: +:/:; s/ +/ /')
	UP=$(uptime -p | sed -E 's/up //; s/ years?,?/y/; s/ weeks?,?/w/; s/ days?,?/d/; s/ hours?,?/h/; s/ minutes?/m/')
	BR=$(git -C "$PANE" branch --show-current 2>/dev/null)
	GIT=""
	[ -n "$BR" ] && GIT="git:$BR "
	DATE=$(date '+%a %d %b')
	HOST=$(hostname -s)

	LW=$((${#SESS} + 2 + 22 + ${#LOAD} + ${#RAM} + ${#DISK}))
	RW=$((17 + ${#GIT} + ${#UP} + ${#DATE} + ${#HOST}))
	W1=$((CW - LW - RW - 2))
	((W1 < 0)) && W1=0
	X1=$((LW + 1))

	TW=0
	n=0
	while IFS='|' read -r a b c z; do
		n=$((n + 1))
		TW=$((TW + ${#a} + ${#b} + ${#c} + 9))
		((z == 1)) && TW=$((TW + 2))
		((n > 1)) && TW=$((TW + 1))
	done < <(tmux list-windows -t "$SESS" -F '#{window_index}:#{window_name}|#{pane_current_path}|#{window_panes}|#{window_zoomed_flag}' 2>/dev/null)
	W2=$(((CW - TW) / 2 - 2))
	((W2 < 0)) && W2=0
	X3=$((CW - W2))

	tmux set -g @s_load "$LOAD" \; set -g @s_ram "$RAM" \; set -g @s_disk "$DISK" \
		\; set -g @s_up "$UP" \; set -g @s_git "$GIT" || exit 0
	return 0
}

f=0
while :; do
	if ((f % 10 == 0)); then
		if ! stats; then
			sleep 1
			continue
		fi
	fi
	{
		read -r L1
		read -r L2
		read -r L3
	} < <(awk -v f="$f" -v W="$CW" \
		-v x1="$X1" -v w1="$W1" -v w2="$W2" -v x3="$X3" -v w3="$W2" "$AWK")
	tmux set -g @w1 "$L1" \; set -g @w2 "$L2" \; set -g @w3 "$L3" \; refresh-client -S 2>/dev/null ||
		tmux has-session 2>/dev/null || exit 0
	sleep "$DELAY"
	f=$((f + 1))
done
