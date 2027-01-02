#!/bin/sh
# Runs a command with a sound server of its own whose speakers are none, so that nobody hears it:
#   with-sound-server.sh pulseaudio|pipewire <command>…
set -eu

server=$1
shift
XDG_RUNTIME_DIR=$(mktemp -d)
export XDG_RUNTIME_DIR RAINDROP_SOUND_SERVER="$server"
unset PULSE_SERVER

started=
stop() {
  # shellcheck disable=SC2086 # one number each
  [ -z "$started" ] || kill $started 2>/dev/null || true
}
trap stop EXIT
run() {
  "$@" > "$XDG_RUNTIME_DIR/$(basename "$1").log" 2>&1 &
  started="$started $!"
}

case "$server" in
  pulseaudio)
    mkdir -p "$XDG_RUNTIME_DIR/pulse"
    run pulseaudio -n --daemonize=no --exit-idle-time=-1 \
      --load="module-native-protocol-unix socket=$XDG_RUNTIME_DIR/pulse/native auth-anonymous=1" \
      --load="module-null-sink sink_name=nowhere"
    ;;
  pipewire)
    if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] || [ -z "${RAINDROP_OWN_BUS:-}" ]; then
      RAINDROP_OWN_BUS=1 exec dbus-run-session -- "$0" "$server" "$@"
    fi
    run pipewire
    sleep 1
    run wireplumber
    run pipewire-pulse
    ;;
  *) echo "no such sound server: $server" >&2; exit 1 ;;
esac

for _ in $(seq 50); do
  pactl info > /dev/null 2>&1 && break
  sleep 0.2
done
if [ "$server" = pipewire ]; then
  pactl load-module module-null-sink sink_name=nowhere > /dev/null
  pactl set-default-sink nowhere
fi
if ! pactl info | grep -E '^(Server Name|Server Version|Default Sink)'; then
  tail -n 50 "$XDG_RUNTIME_DIR"/*.log
  exit 1
fi

status=0
"$@" || status=$?
[ "$status" = 0 ] || tail -n 40 "$XDG_RUNTIME_DIR"/*.log
exit "$status"
