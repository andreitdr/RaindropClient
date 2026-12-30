#!/usr/bin/env bash
# Runs test/integration/ against a throwaway RaindropServer on the test server.
#
#   tool/integration_test.sh                              every file
#   tool/integration_test.sh test/integration/x_test.dart only these
#   --host <address> --user <name>   the server [default: TEST_HOST/TEST_USER in
#                                    ../RaindropServer/deploy.local.env]
#   --port <port>                    the throwaway server's port [default 5097]
#
# The server is built here from ../RaindropServer as it is on disk, copied to ~/raindrop-integration on the
# test server and reached through an SSH tunnel, so no sudo or firewall change is needed. Every test file
# gets a new server with an empty SQLite database, because several need their first account to own it. It
# has no voice, dashboard or rate limits, and never touches the server installed on that machine.
#
# The tests run on this machine, which has to be a Mac (they load the macOS build of the Rust library).
set -euo pipefail

CLIENT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SERVER_DIR="$CLIENT_DIR/../RaindropServer"
CRYPTO_DIR="$CLIENT_DIR/../RaindropCrypto"
REMOTE=raindrop-integration

log()  { printf '\n\033[1;34m==>\033[0m \033[1m%s\033[0m\n' "$1"; }
die()  { printf '\033[1;31m✗\033[0m %s\n' "$1" >&2; exit 1; }

setting() { sed -n "s/^$1=//p" "$SERVER_DIR/deploy.local.env" 2>/dev/null | tail -n 1; }
HOST="$(setting TEST_HOST)"
SSH_USER="$(setting TEST_USER)"
PORT=5097
FILES=()
while [ $# -gt 0 ]; do
    case "$1" in
        --host) [ $# -ge 2 ] || die "--host needs a value"; HOST="$2"; shift 2 ;;
        --user) [ $# -ge 2 ] || die "--user needs a value"; SSH_USER="$2"; shift 2 ;;
        --port) [ $# -ge 2 ] || die "--port needs a value"; PORT="$2"; shift 2 ;;
        -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -*)     die "unknown argument '$1' (try --help)" ;;
        *)      FILES+=("$1"); shift ;;
    esac
done
[ -n "$HOST" ] && [ -n "$SSH_USER" ] || die "no test server: pass --host and --user, or deploy to it once with ./deploy.sh test"
[[ "$HOST" =~ ^[A-Za-z0-9._-]+$ && "$SSH_USER" =~ ^[a-z_][a-z0-9_-]*$ && "$PORT" =~ ^[0-9]{1,5}$ ]] \
    || die "the host, user or port is not a plain value"
cd "$CLIENT_DIR"
[ ${#FILES[@]} -gt 0 ] || FILES=(test/integration/*_test.dart)
for f in "${FILES[@]}"; do [ -f "$f" ] || die "no such test file: $f"; done

PATH="$PATH:/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin"
for tool in ssh dotnet cargo flutter nc; do command -v "$tool" >/dev/null || die "'$tool' was not found"; done

TARGET="$SSH_USER@$HOST"
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o LogLevel=ERROR)
WORK="$(mktemp -d "${TMPDIR:-/tmp}/raindrop-it.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
CONSOLE="$WORK/console"    # lines written here are typed into the server's console
SERVER_LOG="$WORK/server.log"
TUNNEL=""
SERVER=""
STARTED_REMOTE=false

stop_server() {
    [ -n "$SERVER" ] || return 0
    "${SSH[@]}" -n "$TARGET" "p=\$(cat $REMOTE/pid 2>/dev/null) && kill \$p 2>/dev/null
        for i in \$(seq 50); do kill -0 \$p 2>/dev/null || break; sleep 0.2; done
        kill -9 \$p 2>/dev/null; true" || true
    pkill -f -- "-f $CONSOLE\$" 2>/dev/null || true    # no "+" in the pattern: it is a regex
    wait "$SERVER" 2>/dev/null || true
    SERVER=""
}
cleanup() {
    stop_server
    [ -z "$TUNNEL" ] || kill "$TUNNEL" 2>/dev/null || true
    if $STARTED_REMOTE; then "${SSH[@]}" -n "$TARGET" "rm -rf $REMOTE" || true; fi
    rm -rf "$WORK"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

log "Connecting to $TARGET"
"${SSH[@]}" -n "$TARGET" true || die "cannot log in to $TARGET with a key"
RID="$("${SSH[@]}" -n "$TARGET" 'case "$(uname -m)" in x86_64) a=x64 ;; aarch64) a=arm64 ;; armv7l) a=arm ;; *) exit 1 ;; esac
    m=; ls /lib/ld-musl-* >/dev/null 2>&1 && m=musl-; echo "linux-$m$a"')" || die "unsupported processor on $TARGET"
if "${SSH[@]}" -n "$TARGET" "ss -tln 2>/dev/null | grep -q ':$PORT '"; then die "port $PORT is in use on $HOST"; fi
if nc -z 127.0.0.1 "$PORT" 2>/dev/null; then die "port $PORT is in use on this machine; pass --port"; fi

log "Building the Rust library"
(cd "$CRYPTO_DIR" && cargo build --locked -q -p raindrop_crypto_ffi)

log "Building the server for $RID"
dotnet publish "$SERVER_DIR/ServerCli/ServerCli.csproj" -c Release -r "$RID" --self-contained \
    -o "$WORK/server" --nologo -v quiet

log "Copying it to $HOST"
STARTED_REMOTE=true
"${SSH[@]}" -n "$TARGET" "rm -rf $REMOTE && mkdir -p $REMOTE/server"
COPYFILE_DISABLE=1 tar --no-xattrs -czf - -C "$WORK/server" . | "${SSH[@]}" "$TARGET" "tar -xzf - -C $REMOTE/server"
# Sign-ups of many test people from one address: RAINDROP_RATE_LIMITS_ENABLED does not cover this limit.
"${SSH[@]}" -n "$TARGET" "cd $REMOTE/server && cp raindrop.json raindrop.json.orig \
    && sed -i 's/\"anonymousRequestsPerMinute\": *[0-9]*/\"anonymousRequestsPerMinute\": 0/' raindrop.json.orig"

"${SSH[@]}" -N -o ExitOnForwardFailure=yes -L "127.0.0.1:$PORT:127.0.0.1:$PORT" "$TARGET" &
TUNNEL=$!

start_server() {  # start_server <recovery wait in days, empty for the default>
    local edit="cp raindrop.json.orig raindrop.json"
    [ -z "$1" ] || edit="$edit && sed -i 's/\"recoveryWaitDays\": *[0-9.]*/\"recoveryWaitDays\": $1/' raindrop.json"
    "${SSH[@]}" -n "$TARGET" "cd $REMOTE/server && $edit && rm -rf ../data && mkdir ../data"
    : > "$CONSOLE"
    : > "$SERVER_LOG"
    "${SSH[@]}" "$TARGET" "cd $REMOTE/server && echo \$\$ > ../pid && exec env \
        RAINDROP_URLS=https://127.0.0.1:$PORT \
        RAINDROP_TLS_CERTIFICATE_PATH=\$HOME/$REMOTE/data/raindrop.pfx \
        RAINDROP_TLS_IDENTITY_KEY_PATH=\$HOME/$REMOTE/data/server-identity.key \
        RAINDROP_DB_PROVIDER=sqlite \
        RAINDROP_DB_CONNECTION_STRING=\"Data Source=\$HOME/$REMOTE/data/it.db\" \
        RAINDROP_ATTACHMENTS_PATH=\$HOME/$REMOTE/data/attachments \
        RAINDROP_DASHBOARD_ENABLED=false \
        RAINDROP_RATE_LIMITS_ENABLED=false \
        ./ServerCli" < <(tail -n +1 -f "$CONSOLE") > "$SERVER_LOG" 2>&1 &
    SERVER=$!
    local i
    for i in $(seq 100); do
        if grep -q "Raindrop server is running" "$SERVER_LOG" && nc -z 127.0.0.1 "$PORT" 2>/dev/null; then return 0; fi
        kill -0 "$SERVER" 2>/dev/null || break
        sleep 0.3
    done
    cat "$SERVER_LOG" >&2
    die "the test server did not start"
}

FAILED=()
for f in "${FILES[@]}"; do
    log "$f"
    wait_days=""
    short=()
    # Only this file waits out a recovery; its server makes the week a few seconds.
    case "$f" in
        */identity_test.dart) wait_days=0.0002; short=(RAINDROP_TEST_SHORT_RECOVERY=1) ;;
    esac
    start_server "$wait_days"
    env "RAINDROP_TEST_SERVER=localhost:$PORT" "RAINDROP_TEST_CONSOLE=$CONSOLE" \
        "RAINDROP_TEST_CONSOLE_LOG=$SERVER_LOG" ${short[@]+"${short[@]}"} \
        flutter test --reporter compact "$f" || FAILED+=("$f")
    stop_server
done

log "Result"
if [ ${#FAILED[@]} -gt 0 ]; then
    printf '  failed: %s\n' "${FAILED[@]}"
    die "${#FAILED[@]} of ${#FILES[@]} test files failed"
fi
printf '  all %s test files passed\n' "${#FILES[@]}"
