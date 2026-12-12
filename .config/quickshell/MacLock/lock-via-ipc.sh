#!/bin/sh
# Each WlSessionLock instance is used once. Start a fresh IPC-capable instance per lock.
set -u

LOCK_FILE="${XDG_RUNTIME_DIR:-/tmp}/maclock-ipc.lock"
exec 8>"$LOCK_FILE"
flock -w 8 8 || exit 0

get_state() {
    qs -c MacLock ipc call lockscreen state 2>/dev/null || true
}

lock_now() {
    qs -c MacLock ipc call lockscreen lock >/dev/null 2>&1
    exit $?
}

state=$(get_state)
case "$state" in
    ready)
        lock_now
        ;;
    busy)
        # Already locked or currently entering the lock; don't start a competing locker.
        exit 0
        ;;
    stopping)
        # Unlock animation completed, but the prior WlSessionLock process is still exiting.
        tries=0
        while [ "$state" = "stopping" ] && [ "$tries" -lt 60 ]; do
            sleep 0.1
            state=$(get_state)
            tries=$((tries + 1))
        done
        if [ "$state" = "stopping" ]; then
            printf '%s\n' 'MacLock is still shutting down; try the lock key again in a moment.' >&2
            exit 1
        fi
        case "$state" in
            ready) lock_now ;;
            busy) exit 0 ;;
        esac
        ;;
esac

# No live IPC endpoint: create a new single instance, wait for it, then request the lock.
# Close lock FDs 8/9 so the persistent daemon never inherits maclock-ipc.lock or macshell-sleep.lock.
MACLOCK_DAEMON=1 qs -n -c MacLock </dev/null >/dev/null 2>&1 8>&- 9>&- &
daemon_pid=$!
tries=0
while [ "$tries" -lt 60 ]; do
    state=$(get_state)
    case "$state" in
        ready) lock_now ;;
        busy) exit 0 ;;
    esac
    if ! kill -0 "$daemon_pid" 2>/dev/null; then
        break
    fi
    sleep 0.1
    tries=$((tries + 1))
done

printf '%s\n' 'MacLock IPC did not become ready. Check that Quickshell can load the MacLock config.' >&2
exit 1
