# Sourced by the CPU and Metal isolation scripts. Only stop the requested build.
APP="${1:?Provide the absolute path to the running test bundle}"
test -x "$APP/Contents/MacOS/AirStats"
test -n "${2:?Provide a fresh results directory}"
job=com.bjango.istatmenus.status
domain=gui/$(id -u)
plist="$HOME/Library/LaunchAgents/$job.plist"
restore_istat() {
 if ! launchctl print "$domain/$job" >/dev/null 2>&1; then launchctl bootstrap "$domain" "$plist"; fi
 if ! pgrep -x 'iStat Menus Menubar' >/dev/null; then launchctl kickstart "$domain/$job"; fi
}
restore_air(){ if ! pgrep -x AirStats >/dev/null; then open "$APP"; fi; }
stop_air(){
 local pid
 pid=$(pgrep -x AirStats)
 test "$(ps -p "$pid" -o comm=)" = "$APP/Contents/MacOS/AirStats"
 kill -TERM "$pid"
}
launchctl print "$domain/$job" >/dev/null
test "$(ps -p "$(pgrep -x AirStats)" -o comm=)" = "$APP/Contents/MacOS/AirStats"
test -r "$plist"
mkdir "$2"
cd "$2"
trap 'restore_istat || true; restore_air' EXIT
trap 'exit 1' INT TERM HUP
