#!/usr/bin/env bash
# shellcheck disable=SC2016 # Patterns match literal cron text containing $( ).
set -euo pipefail

repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
temp_dir=$(mktemp -d)
trap 'rm -rf "$temp_dir"' EXIT
mkdir "$temp_dir/bin" "$temp_dir/state"
ln -s "$repo_dir/tests/fake-crontab" "$temp_dir/bin/crontab"
ln -s "$repo_dir/tests/fake-aws" "$temp_dir/bin/aws"
export PATH="$temp_dir/bin:$PATH"
export XDG_STATE_HOME="$temp_dir/state"
export FAKE_CRONTAB_FILE="$temp_dir/crontab"

"$repo_dir/scripts/install-cron" --profile test >/dev/null
"$repo_dir/scripts/install-cron" --profile test >/dev/null

if grep -q '^CRON_TZ=' "$FAKE_CRONTAB_FILE"; then printf 'FAIL: grep -q ^CRON_TZ= "$FAKE_CRONTAB_FILE"\n' >&2; exit 1; fi
[[ $(grep -c '^# ec2-on-demand weekly maintenance$' "$FAKE_CRONTAB_FILE") == 1 ]]
grep -qF '0 * * * * [ "$(TZ=America/Chicago date +\%u\%H)" = 603 ] && /usr/bin/flock ' "$FAKE_CRONTAB_FILE"
grep -q ' --profile '\''test'\'' maintain ' "$FAKE_CRONTAB_FILE"
# Cron's minimal PATH must be extended with the directory holding aws.
grep -qF "/usr/bin/env PATH='$temp_dir/bin:/usr/local/bin:/usr/bin:/bin' EC2CTL_LOCK_HELD=1 " "$FAKE_CRONTAB_FILE"
# The installer refuses to install a job that could not find aws.
mkdir "$temp_dir/bin-noaws"
ln -s "$repo_dir/tests/fake-crontab" "$temp_dir/bin-noaws/crontab"
if PATH="$temp_dir/bin-noaws:/usr/bin:/bin" "$repo_dir/scripts/install-cron" --profile test >/dev/null 2>&1; then
  printf 'FAIL: installed without aws on PATH\n' >&2; exit 1
fi

# The guard must pass only at Saturday 03:00 Chicago, across DST, on a UTC host.
guard=$(grep -o '\[ "\$(TZ=America/Chicago date +\\%u\\%H)" = 603 \]' "$FAKE_CRONTAB_FILE" | sed 's/\\%/%/g')
guard_at() { mkdir -p "$temp_dir/clock"; printf '#!/bin/sh\nexec /bin/date -d "%s" "$@"\n' "$1" >"$temp_dir/clock/date"; chmod +x "$temp_dir/clock/date"; PATH="$temp_dir/clock:$PATH" TZ=UTC sh -c "$guard"; }
guard_at '2026-11-28 09:00 UTC'   # Sat 03:00 CST
guard_at '2026-07-11 08:00 UTC'   # Sat 03:00 CDT
if guard_at '2026-11-28 03:00 UTC'; then printf 'FAIL: guard_at 2026-11-28 03:00 UTC\n' >&2; exit 1; fi # Fri 21:00 CST (the old, wrong firing time)
if guard_at '2026-11-28 10:00 UTC'; then printf 'FAIL: guard_at 2026-11-28 10:00 UTC\n' >&2; exit 1; fi # Sat 04:00 CST

# Upgrading from the old CRON_TZ-based entry replaces it cleanly.
printf 'CRON_TZ=America/Chicago\n# ec2-on-demand weekly maintenance\n0 3 * * 6 old\n' >"$FAKE_CRONTAB_FILE"
"$repo_dir/scripts/install-cron" --profile test >/dev/null
if grep -q -e '^CRON_TZ=' -e ' old$' "$FAKE_CRONTAB_FILE"; then printf 'FAIL: grep -q -e ^CRON_TZ= -e  old$ "$FAKE_CRO\n' >&2; exit 1; fi
[[ $(grep -c '^# ec2-on-demand weekly maintenance$' "$FAKE_CRONTAB_FILE") == 1 ]]
printf 'PASS: cron installation is correctly scheduled and idempotent\n'
