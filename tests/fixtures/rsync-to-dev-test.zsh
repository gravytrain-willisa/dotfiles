setopt errexit nounset pipefail
source "$1"

rsync() {
  printf '%s\n' __RSYNC__ "$@" >> "$TEST_RSYNC_LOG"
  return "${TEST_RSYNC_STATUS:-0}"
}
ssh() {
  printf '%s\n' __SSH__ "$@" >> "$TEST_SSH_LOG"
  if [ "${TEST_EXECUTE_REMOTE:-0}" = 1 ]; then
    local remote_command arg
    for arg in "$@"; do
      remote_command="$arg"
    done
    cd "$TEST_REMOTE_HOME" || return 1
    eval "$remote_command"
    return $?
  fi
  return "${TEST_SSH_STATUS:-0}"
}
sudo() {
  local owner
  local -a sudo_args
  [ "$#" -ge 4 ] && [ "$1" = -n ] && [ "$2" = -u ] || fail 'unexpected sudo arguments'
  owner="$3"
  [ "$owner" = test-owner ] || fail "unexpected sudo owner: $owner"
  shift 3
  printf '%s\n' "$PWD" >> "$TEST_SUDO_PWD_LOG"
  [ "$PWD" != "$TEST_REMOTE_HOME" ] || {
    print -u2 -- 'sudo simulation: target user cannot access the SSH login home'
    return 91
  }
  sudo_args=("$@")
  [ "${sudo_args[1]}" = find ] && [ "${sudo_args[2]}" = /safe/destination/. ] || fail 'unexpected permission command'
  sudo_args[2]="$TEST_REMOTE_DEST/."
  command "${sudo_args[@]}"
}
count_calls() {
  awk -v marker="$1" '$0 == marker { count++ } END { print count + 0 }' "$2"
}
fail() { print -u2 -- "rsync test failed: $*"; exit 1; }
expect_failure() {
  local expected="$1" actual
  shift
  if "$@" 2>/dev/null; then
    fail "expected exit $expected: $*"
  else
    actual=$?
  fi
  [ "$actual" -eq "$expected" ] || fail "expected exit $expected, got $actual: $*"
}

: > "$TEST_RSYNC_LOG"
: > "$TEST_SSH_LOG"
# WSL transfers require ssh-login's Linux SSH; the WSL-only block below
# checks the refusal without it.
[ "$PLATFORM" != wsl ] || export DOTFILES_SSH_USE_LOCAL_AGENT=1
bi-dev-copy-qe-all || fail 'bi combined deploy should succeed with stubbed commands'
qs-dev-copy-qe-all || fail 'qs combined deploy should succeed with stubbed commands'
[ "$(count_calls __RSYNC__ "$TEST_RSYNC_LOG")" -eq 10 ] || fail 'expected five rsync transfers per combined deploy'
[ "$(count_calls __SSH__ "$TEST_SSH_LOG")" -eq 10 ] || fail 'expected one permission pass per successful transfer'
grep -F -- "--rsync-path=sudo -n -u 'dev-java-engine-user' rsync" "$TEST_RSYNC_LOG" >/dev/null || fail 'Tomcat/config transfers must run as their destination owner'
grep -F -- "--rsync-path=sudo -n -u 'dev-securequotedirect' rsync" "$TEST_RSYNC_LOG" >/dev/null || fail 'Bedford web transfer must run as its destination owner'
grep -F -- "--rsync-path=sudo -n -u 'dev-quotesearcher' rsync" "$TEST_RSYNC_LOG" >/dev/null || fail 'QuoteSearcher web transfer must run as its destination owner'
grep -F "cd / && sudo -n -u 'dev-java-engine-user' find '/home/dev-java-engine-user/gtconf/.' -type d -exec chmod 775 {} +" "$TEST_SSH_LOG" >/dev/null || fail 'gtconf permission normalization must start outside ubuntu home and resolve the destination symlink as its owner'
grep -F 'chown' "$TEST_SSH_LOG" >/dev/null && fail 'permission normalization must not traverse/chown the destination symlink as root'

: > "$TEST_RSYNC_LOG"
: > "$TEST_SSH_LOG"
: > "$TEST_SUDO_PWD_LOG"
mkdir -p "$TEST_REMOTE_HOME" "$TEST_REMOTE_DEST/nested"
chmod 700 "$TEST_REMOTE_DEST" "$TEST_REMOTE_DEST/nested"
printf 'permission fixture\n' > "$TEST_REMOTE_DEST/nested/file.txt"
chmod 600 "$TEST_REMOTE_DEST/nested/file.txt"
TEST_EXECUTE_REMOTE=1 _rsync-to-dev test-host /safe/destination test-owner \
  "$TEST_HOME/projects/bi-quote-engine/src/main/webapp/index.html" \
  || fail 'permission normalization should run after leaving the inaccessible SSH login home'
[ "$(count_calls / "$TEST_SUDO_PWD_LOG")" -eq 2 ] || fail 'both sudo find passes must run from /'
[ "$(stat -c %a "$TEST_REMOTE_DEST")" = 775 ] || fail 'directory permissions should be normalized to 775'
[ "$(stat -c %a "$TEST_REMOTE_DEST/nested")" = 775 ] || fail 'nested directory permissions should be normalized to 775'
[ "$(stat -c %a "$TEST_REMOTE_DEST/nested/file.txt")" = 664 ] || fail 'file permissions should be normalized to 664'
grep -F "cd / && sudo -n -u 'test-owner' find '/safe/destination/.' -type d -exec chmod 775 {} +" "$TEST_SSH_LOG" >/dev/null || fail 'permission normalization must leave the SSH login home before running as the destination owner'

: > "$TEST_RSYNC_LOG"
: > "$TEST_SSH_LOG"
TEST_RSYNC_STATUS=23
expect_failure 23 bi-dev-copy-qe-all
[ "$(count_calls __RSYNC__ "$TEST_RSYNC_LOG")" -eq 1 ] || fail 'combined deployment must stop after the first rsync failure'
[ "$(count_calls __SSH__ "$TEST_SSH_LOG")" -eq 0 ] || fail 'permission normalization must not run after rsync fails'
unset TEST_RSYNC_STATUS

: > "$TEST_RSYNC_LOG"
: > "$TEST_SSH_LOG"
TEST_RSYNC_STATUS=23
expect_failure 23 bi-dev-copy-qe-properties
[ "$(count_calls __SSH__ "$TEST_SSH_LOG")" -eq 0 ] || fail 'permission normalization must not run after rsync fails'
unset TEST_RSYNC_STATUS

: > "$TEST_RSYNC_LOG"
: > "$TEST_SSH_LOG"
TEST_SSH_STATUS=7
expect_failure 7 qs-dev-copy-qe-properties
[ "$(count_calls __RSYNC__ "$TEST_RSYNC_LOG")" -eq 1 ] || fail 'permission failure test should perform exactly one transfer'
unset TEST_SSH_STATUS

: > "$TEST_RSYNC_LOG"
: > "$TEST_SSH_LOG"
expect_failure 1 _rsync-to-dev test-host /safe/destination test-owner
[ "$(count_calls __RSYNC__ "$TEST_RSYNC_LOG")" -eq 0 ] || fail 'empty source list must not invoke destructive rsync'
expect_failure 1 _rsync-to-dev test-host /safe/destination test-owner "$TEST_EMPTY_HOME/missing-source"
[ "$(count_calls __RSYNC__ "$TEST_RSYNC_LOG")" -eq 0 ] || fail 'missing source must not invoke destructive rsync'
expect_failure 1 _rsync-to-dev test-host /safe/destination 'bad;owner' "$TEST_HOME/projects/bi-quote-engine/src/main/webapp/index.html"
[ "$(count_calls __RSYNC__ "$TEST_RSYNC_LOG")" -eq 0 ] || fail 'invalid owner must not invoke rsync'

old_home="$HOME"
HOME="$TEST_EMPTY_HOME"
expect_failure 1 bi-dev-copy-qe-web
HOME="$old_home"
[ "$(count_calls __RSYNC__ "$TEST_RSYNC_LOG")" -eq 0 ] || fail 'missing source glob must not invoke destructive rsync'

if [ "$PLATFORM" = wsl ]; then
  : > "$TEST_RSYNC_LOG"
  : > "$TEST_SSH_LOG"
  DOTFILES_SSH_USE_LOCAL_AGENT=1 bi-dev-copy-qe-properties || fail 'WSL local-agent rsync should work'
  grep -F 'ControlPath=/tmp/ssh-copy-to-dev-%C' "$TEST_RSYNC_LOG" >/dev/null || fail 'WSL local-agent mode should retain SSH multiplexing'
  grep -F 'ControlPath=/tmp/ssh-copy-to-dev-%C' "$TEST_SSH_LOG" >/dev/null || fail 'WSL local-agent permission SSH should retain multiplexing'
  : > "$TEST_RSYNC_LOG"
  : > "$TEST_SSH_LOG"
  unset DOTFILES_SSH_USE_LOCAL_AGENT
  expect_failure 1 bi-dev-copy-qe-jars
  expect_failure 1 qs-dev-copy-qe-all
  [ "$(count_calls __RSYNC__ "$TEST_RSYNC_LOG")" -eq 0 ] || fail 'WSL must not rsync over Windows SSH without ssh-login'
  [ "$(count_calls __SSH__ "$TEST_SSH_LOG")" -eq 0 ] || fail 'WSL must not run permission SSH without ssh-login'
  refusal="$(_rsync-to-dev test-host /safe/destination test-owner "$TEST_HOME/projects/bi-quote-engine/src/main/webapp/index.html" 2>&1)" \
    && fail 'WSL rsync without ssh-login should fail'
  [[ "$refusal" == *"run 'ssh-login' first"* ]] || fail 'WSL refusal should point at ssh-login'
else
  : > "$TEST_RSYNC_LOG"
  bi-dev-copy-qe-properties || fail 'macOS rsync should work'
  grep -F 'ControlPath=/tmp/ssh-copy-to-dev-%C' "$TEST_RSYNC_LOG" >/dev/null || fail 'macOS should retain SSH multiplexing'
fi