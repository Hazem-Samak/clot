#!/bin/sh
# Inspect the built reader without running it. Both packaging and the
# isolated fixture use these checks, even when --test was not requested.
set -eu
export LC_ALL=C
[ "$#" -eq 2 ]
imports=$1
literals=$2
[ -s "$imports" ] && [ -s "$literals" ] || exit 1
for sym in clock_gettime_nsec_np getuid geteuid getppid getpid sysctlbyname proc_pidpath \
    posix_spawn posix_spawn_file_actions_addchdir_np posix_spawn_file_actions_addopen \
    posix_spawn_file_actions_adddup2 posix_spawn_file_actions_addclose \
    posix_spawn_file_actions_init posix_spawn_file_actions_destroy \
    posix_spawnattr_init posix_spawnattr_destroy posix_spawnattr_setflags \
    posix_spawnattr_setsigdefault posix_spawnattr_setsigmask \
    pipe poll read close waitid waitpid kill getsid getpgid; do
    grep -Eq "(^|[[:space:]])_$sym\$" "$imports" || exit 1
done
# Match full import tokens, including Darwin $ suffixes; never emit input.
awk 'NF {
    s=$NF; sub(/^_+/, "", s); sub(/\$.*/, "", s)
    if (s ~ /^(IO[A-Z]|Authorization|SMJob|CFPreferences|notify_|proc_list|proc_name|exec|set.*[ug]id|setgroups|objc_|OBJC_)/ ||
        s ~ /^(system|popen|posix_spawnp|fork|vfork|socket|connect|connectx|bind|listen|accept|open|openat|creat|fopen|freopen|unlink|unlinkat|rename|renameat|dlopen)$/)
        exit 1
}' "$imports"
awk '
    /^\/usr\/bin\/pmset$/ { fixed = 1 }
    /^battlimit$/ { query = 1 }
    /PowerUI|IOKit|IOService|IOPowerSources|AppleSMC|CFPreferences|Authorization|SMJob|launchd|launchctl|osascript|\/bin\/sh|sudo|IOPSLimit|fixture_host/ { bad = 1 }
    END { if (bad || !fixed || !query) exit 1 }
' "$literals"
