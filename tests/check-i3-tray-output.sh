#!/bin/bash
# Check the i3 bar's tray fallback in usr/share/regolith/i3/config.d/70_bar.
# i3bar draws no tray for "tray_output primary" while no output is primary,
# so the partial marks the first active output primary in that case. The
# command is taken from the partial, joined and expanded as i3 does, and run
# against a fake xrandr that prints a given screen layout and logs the
# changes asked of it.
# Run from the top of the source tree (debian/rules runs it at build time).
set -eu

PARTIAL=usr/share/regolith/i3/config.d/70_bar
status=0
fail() { echo "FAIL: $*"; status=1; }
pass() { echo "ok: $*"; }

if grep -qxF "  tray_output \$wm.bar.trayoutput" "$PARTIAL"; then
  pass "the bar takes its tray output from wm.bar.trayoutput"
else fail "the bar block lacks: tray_output \$wm.bar.trayoutput"; fi
if grep -qxF "set_from_resource \$wm.bar.trayoutput wm.bar.trayoutput primary" "$PARTIAL"; then
  pass "wm.bar.trayoutput defaults to primary"
else fail "wm.bar.trayoutput no longer defaults to primary"; fi
if sed -n '/^Package: regolith-i3-i3xrocks$/,/^$/p' debian/control | tr -d ' ,' | grep -qx x11-xserver-utils; then
  pass "regolith-i3-i3xrocks depends on x11-xserver-utils (xrandr)"
else fail "regolith-i3-i3xrocks doesn't depend on x11-xserver-utils"; fi

# The exec_always lines with their continuation lines joined, as i3 reads them.
# shellcheck disable=SC2016  # $wm.bar.trayoutput is an i3 variable
start='^exec_always --no-startup-id \[ "\$wm\.bar\.trayoutput" = primary \]'
cmd=$(sed -n "/$start/,/[^\\\\]\$/p" "$PARTIAL" \
  | sed -e 's/\\$//' | tr -d '\n' | sed -e 's/^exec_always --no-startup-id //')
if [ -n "$cmd" ]; then pass "the partial runs the tray fallback with exec_always"; else
  fail "no exec_always tray fallback in $PARTIAL"; exit 1; fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"
cat > "$work/bin/xrandr" <<'EOF'
#!/bin/sh
# fake xrandr: the layout comes from $FAKE_QUERY and $FAKE_MONITORS
case "$*" in
  "") cat "$FAKE_QUERY" ;;
  --listactivemonitors) cat "$FAKE_MONITORS"; : >> "$FAKE_LOG.checked" ;;
  *) echo "$*" >> "$FAKE_LOG" ;;
esac
EOF
cat > "$work/bin/i3-msg" <<'EOF'
#!/bin/sh
# fake i3-msg -t subscribe -m '[ "output" ]': with $FAKE_NEXT_QUERY set, the
# outputs change once (the next layout is swapped in) and an output event follows
if [ "$*" != '-t subscribe -m [ "output" ]' ]; then echo "unexpected: i3-msg $*" >> "$FAKE_LOG"; exit 1; fi
if [ -n "${FAKE_NEXT_QUERY:-}" ]; then
  # the change comes after the first check, as in a session
  for _ in $(seq 50); do [ -e "$FAKE_LOG.checked" ] && break; sleep 0.1; done
  cp "$FAKE_NEXT_QUERY" "$FAKE_QUERY"; cp "$FAKE_NEXT_MONITORS" "$FAKE_MONITORS"
  echo '{"change":"unspecified"}'
fi
EOF
chmod +x "$work/bin/xrandr" "$work/bin/i3-msg"

# run_case NAME TRAYOUTPUT EXPECTED-CHANGE (empty: none) ; layout in $work/query, $work/monitors
run_case() {
  local name=$1 tray=$2 want=$3 got
  : > "$work/log"; rm -f "$work/log.checked"
  local run=${cmd//\$wm.bar.trayoutput/$tray}
  cp "$work/query" "$work/query.saved"; cp "$work/monitors" "$work/monitors.saved"
  PATH=$work/bin:$PATH FAKE_QUERY=$work/query FAKE_MONITORS=$work/monitors FAKE_LOG=$work/log \
    timeout 10 sh -c "$run" >/dev/null 2>&1 || true
  mv "$work/query.saved" "$work/query"; mv "$work/monitors.saved" "$work/monitors"
  got=$(cat "$work/log")
  if [ "$got" = "$want" ]; then pass "$name: ${want:-no change}"; else
    fail "$name: expected '${want:-no change}', got '${got:-no change}'"; fi
}

screen=$(printf 'Screen 0: minimum 1 x 1, current 3840 x 1080, maximum 32767 x 32767\n')

# Two active outputs, none primary (a dock, or no xrandr --primary).
printf '%s\n' "$screen" \
  'eDP-1 connected 1920x1080+0+0 (normal left inverted right x axis y axis) 309mm x 174mm' \
  '   1920x1080     60.00*+' \
  'HDMI-1 connected 1920x1080+1920+0 (normal left inverted right x axis y axis) 527mm x 296mm' \
  '   1920x1080     60.00*+' \
  'DP-1 disconnected (normal left inverted right x axis y axis)' > "$work/query"
printf '%s\n' 'Monitors: 2' ' 0: +eDP-1 1920/309x1080/174+0+0  eDP-1' ' 1: +HDMI-1 1920/527x1080/296+1920+0  HDMI-1' > "$work/monitors"
run_case "two outputs, none primary" primary "--output eDP-1 --primary"
run_case "wm.bar.trayoutput HDMI-1" HDMI-1 ""
run_case "wm.bar.trayoutput none" none ""

# The same with HDMI-1 primary: today's behaviour, nothing to do.
sed -i 's/^HDMI-1 connected /HDMI-1 connected primary /' "$work/query"
sed -i 's/ 1: +HDMI-1/ 1: +*HDMI-1/' "$work/monitors"
run_case "HDMI-1 already primary" primary ""

# Undocked: the primary output is gone and the laptop panel is left.
printf '%s\n' "$screen" \
  'eDP-1 connected 1920x1080+0+0 (normal left inverted right x axis y axis) 309mm x 174mm' \
  'HDMI-1 disconnected primary (normal left inverted right x axis y axis)' > "$work/query"
printf '%s\n' 'Monitors: 1' ' 0: +eDP-1 1920/309x1080/174+0+0  eDP-1' > "$work/monitors"
run_case "primary output disconnected" primary "--output eDP-1 --primary"

# A connected output that is switched off is passed over.
printf '%s\n' "$screen" \
  'eDP-1 connected (normal left inverted right x axis y axis) 309mm x 174mm' \
  'DP-2 connected 2560x1440+0+0 (normal left inverted right x axis y axis) 597mm x 336mm' > "$work/query"
printf '%s\n' 'Monitors: 1' ' 0: +DP-2 2560/597x1440/336+0+0  DP-2' > "$work/monitors"
run_case "first output switched off" primary "--output DP-2 --primary"

# Xvfb: one output called screen, no primary.
printf '%s\n' "$screen" 'screen connected 1280x720+0+0 0mm x 0mm' '   1280x720      0.00*' > "$work/query"
printf '%s\n' 'Monitors: 1' ' 0: +screen 1280/338x720/190+0+0  screen' > "$work/monitors"
run_case "Xvfb, no primary" primary "--output screen --primary"

# A primary monitor made with xrandr --setmonitor (no + sign) counts too.
printf '%s\n' 'Monitors: 2' ' 0: left 1280/338x720/190+0+0  screen' ' 1: *right 1280/338x720/190+1280+0' > "$work/monitors"
run_case "primary --setmonitor monitor" primary ""

# While i3 runs, the primary screen is switched off: the output event brings
# the check again. The first check finds HDMI-1 primary and leaves it.
printf '%s\n' "$screen" \
  'eDP-1 connected 1920x1080+0+0 (normal left inverted right x axis y axis) 309mm x 174mm' \
  'HDMI-1 connected primary 1920x1080+1920+0 (normal left inverted right x axis y axis) 527mm x 296mm' > "$work/query"
printf '%s\n' 'Monitors: 2' ' 0: +eDP-1 1920/309x1080/174+0+0  eDP-1' ' 1: +*HDMI-1 1920/527x1080/296+1920+0  HDMI-1' > "$work/monitors"
printf '%s\n' "$screen" \
  'eDP-1 connected 1920x1080+0+0 (normal left inverted right x axis y axis) 309mm x 174mm' \
  'HDMI-1 connected primary (normal left inverted right x axis y axis) 527mm x 296mm' > "$work/next-query"
printf '%s\n' 'Monitors: 1' ' 0: +eDP-1 1920/309x1080/174+0+0  eDP-1' > "$work/next-monitors"
FAKE_NEXT_QUERY=$work/next-query FAKE_NEXT_MONITORS=$work/next-monitors \
  run_case "primary switched off while i3 runs" primary "--output eDP-1 --primary"
FAKE_NEXT_QUERY=$work/next-query FAKE_NEXT_MONITORS=$work/next-monitors \
  run_case "the same with wm.bar.trayoutput none" none ""

# Nothing active: nothing to mark.
printf '%s\n' "$screen" 'eDP-1 connected (normal left inverted right x axis y axis)' > "$work/query"
printf '%s\n' 'Monitors: 0' > "$work/monitors"
run_case "no active output" primary ""

exit $status
