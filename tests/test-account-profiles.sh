#!/bin/bash
# Account profiles, on macOS: applies this repo to a throwaway home with real chezmoi,
# then checks which accounts every kind of shell, agent and app gets there, logging in,
# cloning, Git identities, the gh/opencode/agy wrappers and the settings' validation.
#   [ONLY='c1 e1'] tests/test-account-profiles.sh [<repo folder>]
# All secrets are fake and op, aws, gh, docker, launchctl and the AI tools are stand-ins;
# the real home is only read for nvm.sh. The sections run at the same time, about a
# minute in all. Needs direnv, nvm and starship.
[ "$(uname)" = Darwin ] || { echo "SKIPPED: needs macOS (sandbox-exec, script, plutil)"; exit 0; }
exec </dev/null
unset ${!GIT_@} # started by Git, for example from a hook, it would work on that repository
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null # nor run your own hooks
# The system refuses to start the real login tools from anywhere below, whatever PATH says.
[ -n "$PROFILES_TEST_BOXED" ] || PROFILES_TEST_BOXED=1 exec sandbox-exec -p '(version 1)(allow default)(deny process-exec (regex #"^/(opt/homebrew|usr/local|Applications|Users)/.*/(op|aws|aws-vault|gh|claude|codex|agy|docker|opencode|t3)$") (literal "/bin/launchctl"))' /bin/bash "$0" "$@"
R="$(cd "${1:-$(dirname "$0")/..}" && pwd -P)" || exit 1
# The throwaway home must not be under /Users: the rule above would block its stand-in tools too.
W="$(mktemp -d "${TMPDIR:-/tmp}/profiles-test.XXXXXX")" && W="$(cd "$W" && pwd -P)" || exit 1; H=$W/home; trap 'rm -rf "$W"' EXIT
CZ="$(command -v chezmoi)"; for n in "${NVM_SRC:-}" "$HOME/.nvm/nvm.sh" /opt/homebrew/opt/nvm/nvm.sh; do [ -s "$n" ] && NVM_SRC="$n" && break; done
only(){ case " ${ONLY:-$1} " in *" $1 "*) ;; *) return 1 ;; esac; } # run just some sections
eq(){ if [ "$2" = "$3" ]; then echo "  ok   $1"; else echo "  FAIL $1: got [$2] want [$3]"; fi; }
has(){ case "$2" in *"$3"*) echo "  ok   $1";; *) echo "  FAIL $1: got [$2] want part [$3]";; esac; }
mkdir -p $H/{projects-personal/app,projects-gravytrain/app,projects-gravytrain/dotfiles,projects-acme/app,projects-beta/app,projects-other,.cache,.oh-my-zsh,.nvm/alias,.local/bin}; ln -s projects-gravytrain $H/projects
# Two clients on top of the real profiles: acme has no settings, beta has all of them.
cp -R $R $W/repo; R=$W/repo; python3 -I - $R/.chezmoidata/dotfiles.yaml <<'P'
import sys
p=sys.argv[1]; s=open(p).read(); a='  default: gravytrain\n  list:\n'; assert s.count(a)==1
open(p,'w').write(s.replace(a,a+'    acme: {}\n    beta: {aws_profile: beta-aws, git_owner: AW-Commerce, t3_port: 3999, op_account_id: BETAACC, op_vault_id: BETAVAULT}\n'))
P
printf 'BETA_TOKEN op://Beta/x/credential\nGH_TOKEN op://Beta/gh/credential\n' > $R/dot_config/dotfiles/op-env-vars-beta.txt
echo '# nothing, whatever the real list has' > $R/dot_config/dotfiles/op-env-vars-personal.txt # a profile with an empty list
cz(){ env -i HOME=$H PATH="$PATH" "$CZ" --source=$R --destination=$H --config=$W/none.toml --persistent-state=$W/state --cache=$W/cache "$@"; }
render(){ s="$1"; f="$2"; shift 2; i=$RANDOM$RANDOM; env -i HOME=$H PATH="$PATH" "$CZ" --source="$s" --config=$W/none.toml --persistent-state=$W/s$i --cache=$W/c$i "$@" execute-template < "$s/$f"; }
cat > $H/.local/bin/launchctl <<P
#!/bin/bash
echo "\$*" >> $W/launchctl.log
label="\${2##*/}"
[ ! -e $W/noscreen ] || exit 112
case "\$1" in
print) case "\$2" in gui/*/*) ;; *) exit 0 ;; esac; [ ! -e $W/stuck ] || exit 125; [ -e "$W/loaded.\$label" ] || exit 113 ;;
bootout) [ -e $W/stuck ] || rm -f "$W/loaded.\$label" ;;
bootstrap) touch "$W/loaded.\$(basename "\$3" .plist)" ;;
esac
P
chmod +x $H/.local/bin/launchctl; mkdir -p $H/.t3/bin; printf '#!/bin/sh\nexit 0\n' > $H/.t3/bin/t3; chmod +x $H/.t3/bin/t3
prof(){ HOME=$H PATH=$H/.local/bin:/usr/bin:/bin /bin/bash $W/aip; }
cz apply --exclude=scripts --force && cz execute-template < $R/run_after_0036-account-profiles.sh.tmpl > $W/aip && mkdir -p $H/.claude && prof && echo mine >> $H/.account-profiles/acme/codex/config.toml && cp $W/launchctl.log $W/lc1 && prof || { echo "RESULT: FAIL (chezmoi apply)"; exit 1; }
st_(){ env -i HOME=$H PATH=/usr/bin:/bin DOTFILES_PROFILE=$1 /bin/sh -c '. "$HOME/.config/dotfiles/env.sh"; echo "$DOTFILES_PROFILE_APPLIED"'; }; SG=$(st_ gravytrain); SB=$(st_ beta); SP=$(st_ personal); SA=$(st_ acme); SO=old.x
sof(){ case $1 in gravytrain) echo $SG;; beta) echo $SB;; personal) echo $SP;; acme) echo $SA;; *) echo $SO;; esac; }
{ echo "== chezmoi apply"
  eq "second apply changes nothing" "$(cz status --exclude=scripts)" ""
  eq "docs stay out of home" "$(ls $H | tr '\n' ' ')" "Library projects projects-acme projects-beta projects-gravytrain projects-other projects-personal "
  eq "every script has its own number" "$(ls $R | sed -nE 's/^run_[a-z_]*([0-9]{4})-.*/\1/p' | sort | uniq -d)" ""
  eq "update-all updates the normal T3 Code" "$(render $R dot_zshrc.tmpl --override-data '{"chezmoi":{"os":"linux","kernel":{"osrelease":"generic"}}}' | grep -c '^    env -u T3CODE_HOME t3 update')" 1
  eq "any provider's API key is dropped, in every shell" "$(cd $H/projects-acme; for s in zsh bash; do env -i HOME=$H PATH=/usr/bin:/bin BASH_ENV=$H/.bash_env DOTFILES_PROFILE_APPLIED=$SG OPENROUTER_API_KEY=x OPENCODE_API_KEY=x OPENAI_API_KEY=x MY_API_KEYS=mine "NOTE=a
FAKE_API_KEY=b" $s -c 'env | grep -c "^O.*_API_KEY="; echo $MY_API_KEYS'; done | tr '\n' ' ')" "0 mine 0 mine "
  eq "sign-in folders are private" "$(stat -f %Lp $H/.account-profiles $H/.account-profiles/acme/gh $H/.account-profiles/acme/codex/config.toml | tr '\n' ' ')" "700 700 600 "
  eq "IDE link folder shared" "$(cd $H/.account-profiles/acme/claude/ide && pwd -P)" "$H/.claude/ide"
  eq "one folder per extra profile, own settings kept" "$(ls $H/.account-profiles | tr '\n' ' ')$(tail -1 $H/.account-profiles/acme/codex/config.toml)" "acme beta personal mine"
  mkdir -p $W/lin4/.config/x $W/lin4/.account-profiles/personal; ln -s ../../.config/x $W/lin4/.account-profiles/personal/gh
  has "a sign-in folder that is a link stops the apply" "$(HOME=$W/lin4 PATH=$H/.local/bin:/usr/bin:/bin /bin/bash $W/aip 2>&1; echo "rc=$?")" "personal/gh is a link, so profiles could share sign-ins. Make it a real folder, then apply again.
rc=1"
  A1=$H/Library/LaunchAgents
  eq "one T3 agent per t3_port" "$(ls $A1 | tr '\n' ' ')" "dotfiles.t3.beta.plist dotfiles.t3.personal.plist "
  eq "launchd accepts it" "$(plutil -lint -s $A1/*.plist 2>&1; /usr/libexec/PlistBuddy -c 'Print :ProgramArguments:1' $A1/dotfiles.t3.personal.plist)" personal
  eq "started once, left alone on the next apply" "$(grep -c bootstrap $W/lc1) $(grep -c bootstrap $W/launchctl.log)" "2 2"
  eq "every profile has its folder, without a clone list too" "$([ -d $W/lin2/projects-acme ] || { mkdir $W/lin2; HOME=$W/lin2 PATH=$H/.local/bin:/usr/bin:/bin /bin/bash $W/aip; }; ls $W/lin2 | tr '\n' ' ')" "projects-acme projects-beta projects-personal "
  mkdir $W/lin3; ln -s /tmp $W/lin3/projects-personal
  has "a profile folder that is a link stops the apply" "$(HOME=$W/lin3 PATH=$H/.local/bin:/usr/bin:/bin /bin/bash $W/aip 2>&1; echo "rc=$?")" "must be a real folder, not a link or file. Correct that, then apply again.
rc=1"
  sed 's/t3_agent personal 3783/t3_agent personal 3784/' $W/aip > $W/aip3; HOME=$H PATH=$H/.local/bin:/usr/bin:/bin /bin/bash $W/aip3
  eq "a new port restarts it" "$(grep -c 'bootstrap.*personal' $W/launchctl.log)" 2
  sed '/t3_agent beta/d;s/sleep 0.5/:/' $W/aip > $W/aip2; touch $W/stuck
  has "a new port for one that may not have stopped: said, and the old file stays" "$(HOME=$H PATH=$H/.local/bin:/usr/bin:/bin /bin/bash <(sed 's/t3_agent personal 3783/t3_agent personal 3785/;s/sleep 0.5/:/' $W/aip) 2>&1; echo "rc=$? $(grep -c 'port 3785' $A1/dotfiles.t3.personal.plist)")" "then apply again.
rc=1 0"
  has "one that may not have stopped keeps its file for the next apply" "$(HOME=$H PATH=$H/.local/bin:/usr/bin:/bin /bin/bash $W/aip2 2>&1; echo "rc=$? $(ls $A1 | grep -c beta)")" "then apply again.
rc=1 1"; mv $W/stuck $W/unstuck; HOME=$H PATH=$H/.local/bin:/usr/bin:/bin /bin/bash $W/aip2
  eq "an agent without a t3_port goes, its data stays" "$(ls $A1 | tr '\n' ' ')$(grep bootout $W/launchctl.log | tail -1 | sed 's#gui/[0-9]*/##') $([ -d $H/.account-profiles/beta/t3 ] && echo data)" "dotfiles.t3.personal.plist bootout dotfiles.t3.beta data"
  mkdir -p $W/ssh/Library/LaunchAgents $W/ssh/.t3/bin; touch $W/noscreen $W/ssh/Library/LaunchAgents/dotfiles.t3.old.plist; cp $H/.t3/bin/t3 $W/ssh/.t3/bin/
  sa(){ HOME=$W/ssh PATH=$H/.local/bin:/usr/bin:/bin /bin/bash $W/aip 2>&1; echo "rc=$?"; }
  eq "applied over ssh, nobody at the screen: the files are ready for the next login" "$(sa)$(sa) $(ls $W/ssh/Library/LaunchAgents | tr '\n' ' ')" "rc=0rc=0 dotfiles.t3.beta.plist dotfiles.t3.personal.plist "
  rm $W/noscreen
  na(){ HOME=$W/noapp PATH=$H/.local/bin:/usr/bin:/bin /bin/bash $W/aip 2>&1; echo "rc=$? $(ls $W/noapp/Library/LaunchAgents 2>/dev/null | wc -l | tr -d ' ')"; }; mkdir -p $W/noapp/.t3/bin
  eq "no agent before the T3 app was opened, and none after it is removed" "$(na) $(cp $H/.t3/bin/t3 $W/noapp/.t3/bin/; na) $(rm $W/noapp/.t3/bin/t3; na)" "rc=0 0 rc=0 2 rc=0 0"
  render $R run_after_0036-account-profiles.sh.tmpl --override-data '{"chezmoi":{"os":"linux","kernel":{"osrelease":"microsoft"}}}' > $W/aipl; mkdir $W/lin; HOME=$W/lin /bin/bash $W/aipl
  eq "on WSL: folders, no launchd" "$(ls $W/lin/.account-profiles | tr '\n' ' ')$(grep -c launchctl $W/aipl)" "acme beta personal 0"; } > $W/r0 2>&1
cp $H/.local/bin/gh $W/gh.wrapper; cp $H/.local/bin/agy $W/agy.wrapper
for x in op aws aws-vault gh claude codex agy docker; do printf '#!/bin/sh\necho "STUB %s" >&2; exit 1\n' $x > $H/.local/bin/$x; chmod +x $H/.local/bin/$x; done # nothing here may reach the real ones
: > $H/.oh-my-zsh/oh-my-zsh.sh; echo 24 > $H/.nvm/alias/default
echo 'export GH_TOKEN=FAKE ATLASSIAN_API_KEY=FAKE CLAUDE_OP_SERVICE_ACCOUNT_TOKEN=FAKE' > $H/.cache/op-env-cache-$SG
echo 'export AWS_ACCESS_KEY_ID=FAKE AWS_SECRET_ACCESS_KEY=FAKE AWS_SESSION_TOKEN=FAKE AWS_ACCOUNT_ID=1' > $H/.cache/aws-login-cache-$SG; echo FAKE > $H/.cache/codeartifact-token-gravytrain-gravytrain-$SG
echo 'export BETA_TOKEN=BETA GH_TOKEN=BETA' > $H/.cache/op-env-cache-$SB; echo 'export AWS_ACCESS_KEY_ID=BETA AWS_ACCOUNT_ID=2' > $H/.cache/aws-login-cache-$SB
touch -t 202001010000 $H/.config/dotfiles/op-env-vars*.txt
# prints: @profile, number of gravytrain credentials set, the 1Password account's owner, then where the tools keep their data ("-" = normal folder)
ids(){ awk -v k="$1" '{gsub(/"/,"")} $1==k":" {on=1} on && $1=="op_account_id:" {a=$2} on && $1=="op_vault_id:" {v=$2} a && v {print a a v; exit}' $R/.chezmoidata/dotfiles.yaml; }
IDS_MAIN="$(ids gravytrain)"; IDS_PERS="$(ids personal)"
printf 'IDS_MAIN=%s; IDS_PERS=%s\n' "$IDS_MAIN" "$IDS_PERS" > $W/probe; cat >> $W/probe <<'P'
n=0; for v in GH_TOKEN ATLASSIAN_API_KEY CLAUDE_OP_SERVICE_ACCOUNT_TOKEN AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN CODEARTIFACT_AUTH_TOKEN AWS_SECURITY_TOKEN; do eval "x=\${$v-}"; case "$x" in ""|BETA) ;; *) n=$((n+1));; esac; done
a=none; case "${OP_ACCOUNT-}${AWS_VAULT_OP_DESKTOP_ACCOUNT_ID-}${AWS_VAULT_OP_VAULT_ID-}" in BETAACCBETAACCBETAVAULT) a=beta;; "$IDS_MAIN") a=main;; "$IDS_PERS") a=personal;; ?*) a=MIXED;; esac
o="@${DOTFILES_PROFILE-none} $n $a"; for v in CLAUDE_CONFIG_DIR CODEX_HOME GEMINI_HOME AGY_CLI_FORCE_FILE_TOKEN_STORAGE GH_CONFIG_DIR OPENCODE_DB T3CODE_HOME; do eval "x=\${$v-}"; o="$o ${x:--}"; done; echo "$o" | sed "s#$HOME/.account-profiles#AP#g;s#$HOME/##g"
P
own(){ echo "@$1 ${2:-0} ${3:-main} AP/$1/claude AP/$1/codex AP/$1/antigravity 1 AP/$1/gh AP/$1/opencode/opencode.db AP/$1/t3"; }
MAIN="@gravytrain 7 main - - - - - - -"; PERS="$(own personal 0 personal)"; A="$(own acme)"; B="$(own beta 0 beta)"
as(){ d=$H/.account-profiles/$1; echo "DOTFILES_PROFILE=$1 DOTFILES_PROFILE_APPLIED=$(sof $1) CLAUDE_CONFIG_DIR=$d/claude CODEX_HOME=$d/codex GEMINI_HOME=$d/antigravity AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1 GH_CONFIG_DIR=$d/gh OPENCODE_DB=$d/opencode/opencode.db T3CODE_HOME=$d/t3"; }
AS_MAIN="DOTFILES_PROFILE=gravytrain DOTFILES_PROFILE_APPLIED=$SG GH_TOKEN=x AWS_SECURITY_TOKEN=x OP_ACCOUNT=x"; AS_PERS="$(as personal)"; AS_ACME="$(as acme)"; PIN="DOTFILES_PROFILE_PIN=personal"
E(){ env -i HOME=$H PATH=/usr/bin:/bin TERM=dumb USER=x BASH_ENV=$H/.bash_env "$@"; }
# run in a pseudo-terminal; on a loaded machine `script` sometimes ends without any output, so try again then
tty(){ for try in 1 2 3; do o="$(perl -e "alarm 60; exec @ARGV" script -q /dev/null "$@" | tr -d '\r\004\010' | sed 's/^\^D//')"; [ -z "$o" ] || break; done; printf '%s\n' "$o"; }
T(){ tty env -i HOME=$H PATH=/usr/bin:/bin TERM=dumb USER=x "$@" 2>/dev/null; }
one(){ # <folder> <mode> [env...]
  d="$1"; m="$2"; shift 2; cd "$d" || return; case $m in zsh) E "$@" zsh $W/probe;; zsh-l) E "$@" zsh -l $W/probe;; zsh-i) E "$@" zsh -i $W/probe;; bash) E "$@" /bin/bash $W/probe;; bash-l) E "$@" /bin/bash -l $W/probe;; terminal) T "$@" zsh -i -c ". $W/probe";; termbash) T "$@" /bin/bash -l -i -c ". $W/probe";; esac 2>/dev/null | grep '^@'; }
c(){ # <label> <expected> <folder> <modes> [env...]
  l="$1"; want="$2"; d="$3"; ms="$4"; shift 4; r=""; for m in $ms; do o="$(one "$d" $m "$@")"; [ "$o" = "$want" ] || r="$r $m=[$o]"; done
  eq "$l" "$r" ""; }
ALL="zsh zsh-l zsh-i bash bash-l terminal termbash"; TERMS="terminal termbash"; CHILD="zsh zsh-l zsh-i bash bash-l"
only c1 && (
  c "default folder, by its real name" "$MAIN" $H/projects-gravytrain/app "$ALL"
  c "default folder, through ~/projects" "$MAIN" $H/projects/app "$ALL"
  c "home folder" "$MAIN" $H "zsh bash terminal"
  c "an unlisted folder" "$MAIN" $H/projects-other "zsh bash" ) > $W/c1 2>&1 &
only c2 && (
  c "personal folder" "$PERS" $H/projects-personal/app "$ALL"
  c "personal folder itself, in capitals" "$PERS" $H/PROJECTS-Personal "zsh bash terminal" PWD=$H/PROJECTS-Personal; mkdir -p $H/.account-profiles/personal/t3/worktrees/x
  c "a worktree of its T3 Code, in any terminal" "$PERS" $H/.account-profiles/personal/t3/worktrees/x "zsh bash terminal"; cp -Rp $H $W/home9; H=$W/home9; mv $H/projects-personal $H/x; mv $H/x $H/Projects-Personal
  c "folder in other letters on disk" "$PERS" $H/projects-personal/app "zsh bash" ) > $W/c2 2>&1 &
only c3 && (
  c "client without settings" "$A" $H/projects-acme/app "$ALL"
  c "client with its own logins and 1Password account" "$B" $H/projects-beta/app "$ALL"; cd $H/projects-beta/app
  eq "its logins are its own" "$(E zsh -c 'echo $GH_TOKEN $BETA_TOKEN $AWS_ACCESS_KEY_ID $AWS_ACCOUNT_ID ${AWS_SESSION_TOKEN-none}${CODEARTIFACT_AUTH_TOKEN}')" "BETA BETA BETA 2 none" ) > $W/c3 2>&1 &
only c4 && (
  c "T3 environment: agents and terminals, whatever the folder" "$PERS" $H/projects/app "$ALL" $PIN $AS_PERS
  c "the same if its variables were lost on the way" "$PERS" $H/projects-acme/app "$ALL" $PIN
  c "the normal T3 Code goes by folder" "$MAIN" $H/projects/app "$CHILD" __CFBundleIdentifier=com.t3tools.t3code TERM_PROGRAM=t3code T3CODE_CLI_PATH=x
  c "the same, in a personal project" "$PERS" $H/projects-personal/app "zsh bash" T3CODE_CLI_PATH=x ) > $W/c4 2>&1 &
only c5 && (
  c "personal agent's shells elsewhere" "$PERS" /tmp "$CHILD" $AS_PERS
  c "personal agent's shells in the default and a client's folder" "$PERS" $H/projects/app "zsh bash" $AS_PERS
  c "the same, client" "$PERS" $H/projects-beta/app "zsh bash" $AS_PERS
  c "default agent's shells in a personal folder" "@gravytrain 8 main - - - - - - -" $H/projects-personal/app "$CHILD" $AS_MAIN ) > $W/c5 2>&1 &
only c7 && (
  c "new terminal, personal folder, default parent" "$PERS" $H/projects-personal/app "$TERMS" $AS_MAIN
  c "new terminal, default folder, personal parent" "$MAIN" $H/projects/app "$TERMS" $AS_PERS CODEX_HOME=/mine GH_CONFIG_DIR=/mine
  c "unknown pinned name is ignored" "$MAIN" $H/projects/app "zsh terminal" DOTFILES_PROFILE_PIN=oops ) > $W/c7 2>&1 &
only c8 && (
  c "an app's own folders are left alone" "@gravytrain 7 main /x /x /x 1 - - -" $H/projects/app "zsh bash" GEMINI_HOME=/x CLAUDE_CONFIG_DIR=/x CODEX_HOME=/x AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1
  c "but not another profile's" "$MAIN" $H/projects/app "zsh bash" $(as personal | sed 's/DOTFILES[A-Z_]*=[^ ]* //g')
  c "a personal terminal never uses a folder set elsewhere" "$PERS" $H/projects-personal/app "$TERMS" GEMINI_HOME=/x CODEX_HOME=/x
  c "nonsense profile is ignored" "$MAIN" $H/projects/app "zsh bash" DOTFILES_PROFILE=oops
  c "profile set by hand takes everything along" "$A" $H/projects/app "zsh bash" $AS_MAIN DOTFILES_PROFILE=acme
  c "a folder stripped on the way is set again" "$A" $H/projects/app "zsh bash" DOTFILES_PROFILE=acme DOTFILES_PROFILE_APPLIED=$SA
  c "a removed profile's shell goes by folder and drops its accounts" "$MAIN" $H/projects/app "zsh bash" $(as old)
  c "the same in the shells of a desktop app, which goes by folder" "$MAIN" $H/projects/app "zsh terminal" DOTFILES_PROFILE_APPLIED=gravytrain.older AWS_SECURITY_TOKEN=x
  c "accounts changed since a program started: its new shells drop what they inherit" "$MAIN" $H/projects/app "zsh terminal" DOTFILES_PROFILE=gravytrain DOTFILES_PROFILE_APPLIED=gravytrain.older AWS_SECURITY_TOKEN=x CODEX_HOME=/x
  eq "an unknown name is not passed on as the default" "$(cd $H/projects/app; E DOTFILES_PROFILE=oops bash -c "cd ~/projects-acme; bash $W/probe")" "$A" ) > $W/c8 2>&1 &
only d1 && (
  echo "== env.sh itself"; for sh in /bin/sh /bin/bash zsh /bin/dash; do for d in projects projects-personal; do cd $H/$d/app; o="$(E $sh -c '. "$HOME/.config/dotfiles/env.sh"; echo "rc=$?"' 2>&1)"
  eq "silent under ${sh##*/} in ~/$d" "$o" "rc=0"; done; done
  mkdir $W/gone; cd $W/gone; rmdir $W/gone
  eq "silent in a deleted folder" "$(E zsh -c 'echo "@$DOTFILES_PROFILE"' 2>&1)" "@gravytrain"
  K="GITHUB_TOKEN=k OPENAI_API_KEY=k AWS_PROFILE=k"; printf '#!/bin/bash\necho "@${GITHUB_TOKEN:-gone} ${OPENAI_API_KEY:-gone} ${AWS_PROFILE:-gone}"\n' > $W/release; chmod +x $W/release
  cd $H/projects-personal/app
  eq "keys given to a script in a personal shell arrive" "$(E zsh -c "$K $W/release") $(T zsh -i -c "$K zsh -i -c $W/release" | grep "^@")" "@k k k @k k k"; cd $H/projects/app
  eq "and in a default one, cron included" "$(E zsh -c "$K $W/release") $(E $K $W/release)" "@k k k @k k k"
  cd $H/projects-acme
  eq "values set on purpose in a client shell arrive" "$(E zsh -c 'CODEX_HOME=/mine GITHUB_TOKEN=k bash -c "echo \$CODEX_HOME \$GITHUB_TOKEN"')" "/mine k"
  eq "tokens and credential files of another profile are dropped" "$(E DOTFILES_PROFILE_APPLIED=$SG GH_ENTERPRISE_TOKEN=x AWS_BEARER_TOKEN_BEDROCK=x AWS_SHARED_CREDENTIALS_FILE=x AWS_WEB_IDENTITY_TOKEN_FILE=x GOOGLE_APPLICATION_CREDENTIALS=x CLAUDE_CODE_OAUTH_TOKEN=x CODEX_ACCESS_TOKEN=x BETA_TOKEN=x OLD_CODEARTIFACT_AUTH_TOKEN=x OP_SESSION_abc=x OP_CONNECT_TOKEN=x ANTHROPIC_PROFILE=x ANTHROPIC_FOUNDRY_AUTH_TOKEN=x CLAUDE_CODE_USE_FOUNDRY=1 zsh -c 'echo "${ANTHROPIC_PROFILE-}${ANTHROPIC_FOUNDRY_AUTH_TOKEN-}${CLAUDE_CODE_USE_FOUNDRY-}${OP_SESSION_abc-}${OP_CONNECT_TOKEN-}${OLD_CODEARTIFACT_AUTH_TOKEN-}${GH_ENTERPRISE_TOKEN-}${AWS_BEARER_TOKEN_BEDROCK-}$(echo "$AWS_SHARED_CREDENTIALS_FILE" | sed "s#.*/acme/aws/credentials##")${AWS_WEB_IDENTITY_TOKEN_FILE-}${GOOGLE_APPLICATION_CREDENTIALS-}${CLAUDE_CODE_OAUTH_TOKEN-}${CODEX_ACCESS_TOKEN-}${BETA_TOKEN-}none"')" none
  st(){ (cd $H/$1 && E bash $H/.local/bin/dotfiles-env-status 2>&1 | grep -v SSH | cut -c1-24 | tr '\n' '|'); }
  eq "status in each profile" "$(st projects/app) $(st projects-personal/app) $(st projects-beta/app)" "profile  gravytrain|ok       1Password env v|ok       AWS credentials| profile  personal| profile  beta|ok       1Password env v|ok       AWS credentials|" ) > $W/d1 2>&1 &
only d2 && (
  cp -Rp $H $W/home3; H=$W/home3; echo 'export PATH="$HOME/.local/bin:$PATH"' >> $H/.zprofile; printf '#!/bin/bash\ncd /tmp && exec /bin/bash %s/probe\n' $W > $H/.local/bin/claude; chmod +x $H/.local/bin/claude; PERS="$(own personal 0 personal)"
  cd $H/projects-personal/app
  eq "agent from 'zsh -l -c', its shell in /tmp" "$(E zsh -l -c claude 2>/dev/null)" "$PERS"; mv $H/.config/dotfiles/op-env-vars.txt $W/moved
  eq "inherited token dropped without the manifest file" "$(E GH_TOKEN=x zsh -c 'echo "${GH_TOKEN-none}"')" none; mv $W/moved $H/.config/dotfiles/op-env-vars.txt
  # what a desktop app copies at start: a login shell's exported variables, no tty. Then its own shells, in both kinds of folder.
  cd $H; E zsh -ilc 'command env' 2>/dev/null > $W/copied
  eq "a desktop app copies no profile or sign-in folder" "$(grep -cE '^(DOTFILES_PROFILE|CLAUDE_CONFIG_DIR|CODEX_HOME|GEMINI_HOME|GH_CONFIG_DIR|OPENCODE_DB|T3CODE_HOME)=' $W/copied) of $(grep -c '^GH_TOKEN=FAKE' $W/copied), $(sed -n 's/^DOTFILES_PROFILE_APPLIED=//p' $W/copied)" "0 of 1, $SG"
  app(){ cd $H/$1; a=(); while IFS= read -r l; do case "$l" in _*|PWD=*|SHLVL=*|OLDPWD=*) ;; [A-Z]*=*) a+=("$l");; esac; done < $W/copied; env -i "${a[@]}" /bin/bash $W/probe 2>/dev/null; }
  eq "such an app's shells go by folder" "$(app projects/app) $(app projects-personal/app)" "$MAIN $PERS"
  printf '#!/bin/bash\ncd ~/projects-personal/app && exec /bin/bash %s/probe\n' $W > $H/.local/bin/wclaude; chmod +x $H/.local/bin/wclaude; cd $H/projects/app
  eq "agent from a default terminal keeps its account in a personal folder" "$(T zsh -i -c wclaude | grep '^@')" "$MAIN"
  printf '#!/bin/sh\n. %s/probe\necho "@pin=${DOTFILES_PROFILE_PIN-none} $(env | grep -cE "^(T3CODE_|TERM_PROGRAM=)")"\n' $W > $H/.local/bin/open; chmod +x $H/.local/bin/open; cd $H/projects-personal/app; O="@none 0 none - - - - - - -|@pin=none 0|"
  eq "'open' starts an app clean: from a personal terminal, from a personal T3 environment, with folders set by hand" "$(T zsh -i -c "open x" | grep '^@' | tr '\n' '|')$(T $PIN TERM_PROGRAM=t3code T3CODE_CLI_PATH=x zsh -i -c "open x" | grep '^@' | tr '\n' '|')$(cd $H/projects/app; T zsh -i -c 'export CODEX_HOME=/mine; open x' | grep '^@' | tr '\n' '|')" "$O$O$O" ) > $W/d2 2>&1 &
only o1 && (
  echo "== opencode"; cp -Rp $H $W/home6; H=$W/home6; mkdir $H/realbin; printf '#!/bin/sh\necho "@${OPENCODE_DB-none} $*" | sed "s#$HOME/.account-profiles#AP#"\n' > $H/realbin/opencode; chmod +x $H/realbin/opencode; cp $W/gh.wrapper $H/.local/bin/gh; sed -i "" 's#^for dir in $PATH .*; do#&\
  case "$dir" in /opt/homebrew/*|/usr/local/*) continue ;; esac#' $H/.local/bin/{opencode,gh} # env.sh puts the real Homebrew first
  oc(){ cd $H/$1; shift; E PATH=$H/realbin:/usr/bin:/bin perl -e 'alarm 5; exec @ARGV' bash -c '~/.local/bin/opencode "$@"' x "$@" 2>&1; }; P="@AP/personal/opencode/opencode.db"
  eq "default profile: untouched" "$(oc projects/app run x)$(oc projects/app service restart)" "@none run x@none service restart"
  eq "others: private server, own sign-ins" "$(oc projects-personal/app run x)$(oc projects-personal/app)$(oc projects-personal/app plugin list)$(oc projects-personal/app mcp list)" "$P --standalone run x$P --standalone$P --standalone plugin list$P --standalone mcp list"
  eq "what refuses --standalone, and how T3 Code starts it" "$(oc projects-personal/app serve --port=1)$(oc projects-personal/app mcp add)$(oc projects-personal/app --version)" "$P serve --port=1$P mcp add$P --version"
  has "others can't manage the default's server" "$(oc projects-personal/app service stop)" "manages the installation and server of the 'gravytrain'"; cd $H/projects-personal/app
  eq "typed in a terminal, with another opencode first on PATH" "$(T PATH=$H/realbin:/usr/bin:/bin zsh -i -c 'opencode run x; /bin/sh -c "opencode run y"' | grep '^@' | tr '\n' ' ')" "$P --standalone run x $P --standalone run y "
  eq "started without any shell, in a personal folder" "$(cd $H/projects-personal/app; env -i HOME=$H PATH=$H/realbin:/usr/bin:/bin $H/.local/bin/opencode run x)" "$P --standalone run x"
  printf '#!/bin/sh\necho "@${GH_TOKEN-none} $*"\n' > $H/realbin/gh; chmod +x $H/realbin/gh; gh(){ cd $H/$1; shift; E PATH=$H/realbin:/usr/bin:/bin "$@" 2>&1; }
  has "gh in the default profile, no token and no sign-in: refused too" "$(mv $H/.cache/op-env-cache-$SG $W/oc; gh projects/app zsh -c 'gh pr list')" "gh: the 'gravytrain' profile is not signed in"; mkdir -p $H/.config/gh; printf 'github.com:\n    user: me\n' > $H/.config/gh/hosts.yml
  eq "signed in: works" "$(gh projects/app zsh -c 'gh pr list')" "@ pr list"; mv $W/oc $H/.cache/op-env-cache-$SG
  eq "gh in the default profile: untouched, a token for one command arrives" "$(gh projects/app sh -c '~/.local/bin/gh pr list; GH_TOKEN=mine ~/.local/bin/gh pr list')$(gh projects/app zsh -c 'gh pr list; GH_TOKEN=mine gh pr list')" "@none pr list
@mine pr list@FAKE pr list
@mine pr list"
  has "gh in a profile that isn't signed in: refused" "$(gh projects-personal/app zsh -c 'gh pr list; echo "rc=$?"; gh auth login; gh auth token' | tr '\n' '|')" "not signed in to GitHub. Run 'gh auth login' in its folder (or op-login, if it keeps GH_TOKEN in 1Password).|rc=4|@none auth login --insecure-storage|gh: the 'personal'"
  printf 'github.com:\n    users:\n        me:\n    user: me\n' > $H/.account-profiles/personal/gh/hosts.yml
  has "a sign-in kept in the shared keychain does not count there" "$(gh projects-personal/app zsh -c 'gh pr list')" "not signed in"; hy(){ printf 'github.com:\n    users:\n        me:\n%s        other:\n%s    git_protocol: ssh\n    user: me\n' "$1" "$2" > $H/.account-profiles/personal/gh/hosts.yml; gh projects-personal/app zsh -c 'gh pr list >/dev/null 2>&1; echo $?'; }; O1='            oauth_token: x
'; O2='            refreshable_oauth_token:
                access_token: x
                refresh_token: x
'
  eq "either kind of sign-in of the active user counts, another user's does not" "$(hy "$O2" "") $(hy "" "$O1") $(hy "" "$O2") $(hy "$O1" "")" "0 4 4 0"
  eq "signed in, or with a token: works" "$(gh projects-personal/app zsh -c 'gh pr list') $(gh projects-acme zsh -c 'GH_TOKEN=t gh pr list') $(gh projects-beta zsh -c 'gh pr list')" "@none pr list @t pr list @BETA pr list"
  printf '#!/bin/sh\necho "@${GH_TOKEN-none}"\n' > $H/realbin/gh
  eq "started directly by a program from before a change of accounts: the old token is not used" "$(cd $H/projects/app; for p in gravytrain beta; do env -i HOME=$H PATH=$H/realbin:/usr/bin:/bin DOTFILES_PROFILE=$p DOTFILES_PROFILE_APPLIED=$p.older GH_TOKEN=old $H/.local/bin/gh pr list; done; env -i HOME=$H PATH=$H/realbin:/usr/bin:/bin DOTFILES_PROFILE_APPLIED=gravytrain.older GH_TOKEN=old $H/.local/bin/gh pr list; env -i HOME=$H PATH=$H/realbin:/usr/bin:/bin DOTFILES_PROFILE_APPLIED=$SG GH_TOKEN=mine $H/.local/bin/gh pr list)" "@FAKE
@BETA
@FAKE
@mine"; printf '#!/bin/sh\necho "@${GH_TOKEN-none} $*"\n' > $H/realbin/gh
  eq "a wrapper that only gets the profile's name uses its folders" "$(cd $H/projects/app; for x in "opencode run x" "gh auth status"; do env -i HOME=$H PATH=$H/realbin:/usr/bin:/bin DOTFILES_PROFILE=personal sh -c "~/.local/bin/$x"; done; printf '#!/bin/sh\necho "$GH_CONFIG_DIR"\n' > $H/realbin/gh; env -i HOME=$H PATH=$H/realbin:/usr/bin:/bin DOTFILES_PROFILE=personal $H/.local/bin/gh auth status | sed "s#$H/##")" "$P --standalone run x
@none auth status
.account-profiles/personal/gh"
  printf '#!/bin/sh\necho "@$*"\n' > $H/realbin/gh; printf 'corp.test:\n    users:\n        me:\n            oauth_token: x\n    user: me\n' > $H/.account-profiles/acme/gh/hosts.yml
  has "a sign-in on another host does not count" "$(gh projects-acme zsh -c 'gh pr list')" "not signed in"
  eq "but does for that host; its token too" "$(gh projects-acme zsh -c 'GH_HOST=corp.test gh pr list; GH_HOST=other.test GH_ENTERPRISE_TOKEN=x gh pr list; GH_HOST=other.test GH_TOKEN=x gh pr list 2>/dev/null; echo $?' | tr '\n' ' ')" "@pr list @pr list 4 "
  eq "or everything but its folders" "$(cd $H/projects/app; for x in opencode gh; do env -i HOME=$H PATH=$H/realbin:/usr/bin:/bin DOTFILES_PROFILE=personal DOTFILES_PROFILE_APPLIED=$SP GH_TOKEN=x sh -c "[ $x = opencode ] || printf '#!/bin/sh\necho \$GH_CONFIG_DIR\n' > ~/realbin/gh; ~/.local/bin/$x run x" | sed "s#$H/##"; done)" "$P --standalone run x
.account-profiles/personal/gh"
  printf '#!/bin/sh\necho "$GH_PATH"\n' > $H/realbin/gh
  eq "gh gives Git and its extensions the wrapper to call" "$(gh projects/app zsh -c 'gh auth setup-git')" "$H/.local/bin/gh"
  eq "found with a bare PATH, as Git's helper" "$(mkdir $H/brew; printf '#!/bin/sh\necho found\n' > $H/brew/gh; chmod +x $H/brew/gh; sed "s#/opt/homebrew/bin /home#$H/brew /home#" $H/.local/bin/gh > $W/ghb; cd $H/projects/app; env -i HOME=$H PATH=/usr/bin:/bin GH_TOKEN=x /bin/sh $W/ghb auth git-credential)" found
  has "gh in a Git hook of an IDE with the default logins, in a personal repository: that profile's sign-in" "$(cd $H/projects-personal/app; printf '#!/bin/sh\necho "@${GH_TOKEN-none} ${GH_CONFIG_DIR##*/.account-profiles/}"\n' > $H/realbin/gh; env -i HOME=$H PATH=$H/realbin:/usr/bin:/bin DOTFILES_PROFILE_APPLIED=$SG GH_TOKEN=FAKE /bin/sh -c '~/.local/bin/gh pr list')" "@none personal/gh"
  eq "not installed" "$(E bash -c '~/.local/bin/opencode x' 2>&1; echo $?)" "opencode: not installed (see brew-packages.txt)
127" ) > $W/o1 2>&1 &
only y1 && (
  echo "== agy"; cp -Rp $H $W/homey; H=$W/homey; mkdir $H/realbin; sed "s#$W/home'#$H'#" $W/agy.wrapper > $H/.local/bin/agy; chmod +x $H/.local/bin/agy; sed -i "" 's#^for dir in $PATH .*; do#&\
  case "$dir" in /opt/homebrew/*|/usr/local/*) continue ;; esac#' $H/.local/bin/agy
  printf '#!/bin/sh\necho "@${GEMINI_HOME-none} ${AGY_CLI_FORCE_FILE_TOKEN_STORAGE-none} ${GEMINI_API_KEY-none} $*" | sed "s#%s/.account-profiles#AP#g"\n' $H > $H/realbin/agy; chmod +x $H/realbin/agy
  D=$H/.account-profiles; ag(){ cd $H/$1; shift; perl -e 'alarm 10; exec @ARGV' env -i HOME=$H PATH=$H/.local/bin:$H/realbin:/usr/bin:/bin "$@" 2>&1; }; Y="@AP/personal/antigravity 1 none --gemini_dir=AP/personal/antigravity"
  eq "default profile: untouched" "$(ag projects/app agy login --status)$(ag . zsh -c 'agy')" "@none none none login --status@none none none "
  eq "others: their own folder, from every kind of start" "$(for x in "agy login --status" "zsh -c 'agy login --status'" "env BASH_ENV=$H/.bash_env bash -c 'agy login --status'"; do eval "ag projects-personal/app $x"; done; cd $H/projects-personal/app; T PATH=$H/realbin:/usr/bin:/bin zsh -i -c 'agy login --status' | grep '^@' | tr -d '\r')" "$Y login --status
$Y login --status
$Y login --status
$Y login --status"
  eq "each its own; a folder given by hand comes last, so it wins" "$(ag projects-acme agy x)$(ag projects-personal/app agy --gemini_dir=/x y)" "@AP/acme/antigravity 1 none --gemini_dir=AP/acme/antigravity x$Y --gemini_dir=/x y"
  eq "a wrapper that only gets the profile's name, or everything but its folder" "$(ag projects/app env DOTFILES_PROFILE=personal agy x)$(ag projects/app env DOTFILES_PROFILE=personal DOTFILES_PROFILE_APPLIED=$SP agy x)" "$Y x$Y x"
  eq "after cd-projects back to the default: untouched" "$(ag projects-personal/app zsh -c 'unset DOTFILES_PROFILE; cd ~/projects/app; DOTFILES_PROFILE=gravytrain agy x')" "@none none none x"
  eq "a GEMINI_HOME from outside changes nothing: the normal folder, another profile's, T3 Code's in its agent's shell" "$(for g in .gemini .account-profiles/acme/antigravity .account-profiles/personal/t3/userdata/providers/antigravity/abc; do ag projects-personal/app env $(as personal) GEMINI_HOME=$H/$g agy login; done)" "$Y login
$Y login
$Y login"
  eq "another program's acp: the profile's folder" "$(ag projects-personal/app agy acp)" "$Y acp"
  mv $H/realbin/agy $H/realbin/agy.real; printf '#!/bin/bash\nexec "%s" "$@"\n' $H/realbin/agy.real > $H/realbin/agy; chmod +x $H/realbin/agy # like Homebrew's
  T3="acp --gemini-dir $H/.t3/x --app-data-dir antigravity-acp"
  eq "T3 Code's own folder and key are left alone: in Personal's, in the app with a personal project, with no profile applied yet" "$(for a in "$(as personal)" "DOTFILES_PROFILE_APPLIED=$SG" A=; do ag projects-personal/app env $a BASH_ENV=$H/.bash_env GEMINI_HOME=/t3 AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1 GEMINI_API_KEY=k agy $T3; done)" "@/t3 1 k $T3
@/t3 1 k $T3
@/t3 1 k $T3"
  eq "nor with a HOME of T3 Code's own" "$(mkdir $W/t3home; ag projects-personal/app env DOTFILES_PROFILE=personal DOTFILES_PROFILE_APPLIED=$SP BASH_ENV=$H/.bash_env HOME=$W/t3home GEMINI_API_KEY=k agy usage)" "@none none k usage"
  eq "what Antigravity starts still finds BASH_ENV" "$(printf '#!/bin/sh\necho "$BASH_ENV"\n' > $H/realbin/agy.real; ag projects-personal/app env BASH_ENV=$H/.bash_env agy $T3)" "$H/.bash_env"
  eq "also with a PATH without the system's tools" "$(printf '#!/bin/bash\necho "$GEMINI_HOME"\n' > $H/realbin/agy; ag projects-personal/app env BASH_ENV=$H/.bash_env GEMINI_HOME=/t3 PATH=$H/.local/bin:$H/realbin $H/.local/bin/agy $T3)" /t3
  eq "a launcher in another language" "$(printf '#!/usr/bin/perl\nprint "perl @ARGV[0]\\n";\n' > $H/realbin/agy; ag projects-personal/app agy $T3)" "perl acp"
  eq "without env.sh it stops, rather than use the default profile's sign-in" "$(mv $H/.config/dotfiles/env.sh $W/envy; ag projects-personal/app env DOTFILES_PROFILE=personal sh -c 'for s in "" sh bash; do o="$($s ~/.local/bin/agy login 2>&1)" && echo went on; case "$o" in *"perl login"*) echo ran it;; *"tell the account profile"*) echo stopped;; esac; done' | tr '\n' ' '; mv $W/envy $H/.config/dotfiles/env.sh; env -i PATH=$H/realbin:/usr/bin:/bin $H/.local/bin/agy login >/dev/null 2>&1 || echo no HOME: stopped)" "stopped stopped stopped no HOME: stopped"
  Q="$W/a \$x'\`y"; mkdir -p "$Q"; HOME="$Q" "$CZ" --source=$R --config=$W/none.toml --persistent-state=$W/sq --cache=$W/cq execute-template < $R/dot_local/bin/executable_agy.tmpl | grep -- '-ef .*as_is=1' > $W/agyq
  eq "a home with characters special to the shell" "$(for s in sh bash; do HOME="$Q" $s -c 'as_is=; . "$1"; echo "[$as_is]"' x $W/agyq; HOME=/ $s -c 'as_is=; . "$1"; echo "[$as_is]"' x $W/agyq; done | tr -d '\n')" "[][1][][1]"
  eq "not installed" "$(rm $H/realbin/agy; ag projects-personal/app agy x; echo $?)" "agy: not installed (see brew-packages.txt)
127" ) > $W/y1 2>&1 &
only t1 && (
  echo "== t3-profile"; cp -Rp $H $W/home7; H=$W/home7; printf '#!/bin/bash\n. %s/probe; echo "@$* in ${PWD##*/} ${T3CODE_CLI_PATH-none} pin=$DOTFILES_PROFILE_PIN" | sed "s#$HOME/.account-profiles#AP#"; cd ~/projects/app; for s in zsh bash; do $s %s/probe; done\n' $W $W > $H/.t3/bin/t3; PERS="$(own personal 0 personal)"
  S="$PERS|@serve --base-dir AP/personal/t3 --host 127.0.0.1 --port 3783 in projects-personal none pin=personal|$PERS|$PERS|"; tp(){ E "$@" 2>&1 | tr '\n' '|'; }; cd $H/projects/app
  eq "as launchd starts it" "$(cd /; env -i HOME=$H PATH=/usr/bin:/bin /bin/bash $H/.local/bin/t3-profile personal 2>&1 | tr '\n' '|')" "$S"
  eq "from a default agent, a client's agent and inside T3 Code" "$(tp $AS_MAIN bash $H/.local/bin/t3-profile personal)$(tp $AS_ACME bash $H/.local/bin/t3-profile personal)$(tp T3CODE_CLI_PATH=x T3CODE_HOME=/x bash $H/.local/bin/t3-profile personal)" "$S$S$S"
  eq "from a personal shell with other folders and keys set by hand" "$(tp $AS_PERS CODEX_HOME=/x GH_CONFIG_DIR=/x GH_TOKEN=x bash $H/.local/bin/t3-profile personal)" "$S"
  has "pairing" "$(tp bash $H/.local/bin/t3-profile personal pair)" "|@pair --base-dir AP/personal/t3 in"
  has "pairing over Tailscale: on the profile's own port, other options passed on" "$(tp bash $H/.local/bin/t3-profile personal pair --tailscale --ttl 1h)" "|@pair --base-dir AP/personal/t3 --tailscale --ttl 1h --tailscale-serve-port 8443 in"
  has "a port given by hand wins" "$(tp bash $H/.local/bin/t3-profile beta pair --tailscale --tailscale-serve-port 9443)" "|@pair --base-dir AP/beta/t3 --tailscale --tailscale-serve-port 9443 in"
  eq "no t3_tailscale_port: says so, shares nothing" "$(tp bash $H/.local/bin/t3-profile beta pair --tailscale | grep -c "^t3-profile: 'beta' has no t3_tailscale_port[^@]*$")" 1
  render $R dot_local/bin/executable_t3-profile.tmpl --override-data '{"chezmoi":{"os":"linux","kernel":{"osrelease":"microsoft"}}}' > $W/t3-linux
  has "restart on WSL: says how, starts nothing" "$(tp bash $W/t3-linux personal restart; E bash $W/t3-linux personal restart >/dev/null 2>&1; echo "rc=$?")" "press Ctrl-C in the terminal where 't3-profile personal' runs, then run 't3-profile personal' again in a new terminal.|rc=64"
  has "a profile without a port" "$(tp bash $H/.local/bin/t3-profile acme)" "profiles with a t3_port: beta personal"; echo 'export DOTFILES_PROFILE=gravytrain' > $W/old.sh; cp $H/.config/dotfiles/env.sh $W/new.sh; cp $W/old.sh $H/.config/dotfiles/env.sh
  has "an env.sh without profiles: does not start" "$(tp bash $H/.local/bin/t3-profile personal)" "not starting T3 Code with other accounts"; cp $W/new.sh $H/.config/dotfiles/env.sh; mv $H/.t3/bin/t3 $H/x
  has "no T3 Code" "$(tp bash $H/.local/bin/t3-profile personal)" "not installed" ) > $W/t1 2>&1 &
only l1 && (
  echo "== logins per profile"; cp -Rp $H $W/home8; H=$W/home8; rm -f $H/.cache/*-*
  cat > $W/login.in <<'P'
op() { [ "$1" = inject ] && sed "s#=.*#=new-$DOTFILES_PROFILE-$OP_ACCOUNT#"; }; aws() { echo 7; }; docker() { :; }; codeartifact_auth() { :; }; ecr_auth() { :; }; aws-vault() { echo "export AWS_ACCESS_KEY_ID=key-$2"; }
r() { echo "@$DOTFILES_PROFILE gh=${GH_TOKEN-none} beta=${BETA_TOKEN-none} aws=${AWS_ACCESS_KEY_ID-none}"; }
cd ~/projects-beta/app; login-all; r; cd ~/projects-personal/app; r; login-all; aws-login gravytrain; aws-login kgm; aws-login beta-aws; aws-login unheard-of; r; cd ~/projects/app; r; login-all; r; aws-login beta-aws; cd ~/projects-beta; r; ls ~/.cache | sed 's/^/@file /'
P
  cd $H; T zsh -i -c ". $W/login.in" > $W/login.out 2>&1; ACC=$(sed -n 's/^export OP_ACCOUNT=//p; s/^  export OP_ACCOUNT="\(.*\)"/\1/p' $H/.config/dotfiles/env.sh | grep -v BETA | head -1)
  eq "one terminal, logging in per profile" "$(grep '^@[a-z]* gh' $W/login.out | sed "s/$ACC/MAINACC/" | tr '\n' '|')" "@beta gh=new-beta-BETAACC beta=new-beta-BETAACC aws=key-beta-aws|@personal gh=none beta=none aws=none|@personal gh=none beta=none aws=key-unheard-of|@gravytrain gh= beta=none aws=none|@gravytrain gh=new-gravytrain-MAINACC beta=none aws=key-gravytrain|@beta gh=new-beta-BETAACC beta=new-beta-BETAACC aws=key-beta-aws|"
  cp $H/.config/dotfiles/op-env-vars-beta.txt $W/bm; echo 'LATER_TOKEN op://Beta/later/credential' >> $H/.config/dotfiles/op-env-vars-beta.txt; cd $H
  eq "a name added while a terminal is open does not follow to another profile" "$(T zsh -i -c '. <(head -1 '$W'/login.in); cd ~/projects-beta; op-login; echo "@${LATER_TOKEN:+set}"; bash -c "echo @\${LATER_TOKEN:+set}"; cd ~/projects; echo "@${LATER_TOKEN-none}"' | grep '^@' | tr '\n' ' ')" "@set @set @none "; cp $W/bm $H/.config/dotfiles/op-env-vars-beta.txt
  mkdir $W/keep; cp $H/.cache/* $W/keep 2>/dev/null; touch $H/.cache/op-env-cache-$SB; mv $H/.config/dotfiles/op-env-vars-beta.txt $W/bm
  eq "saved logins without a list are not loaded" "$(cd $H/projects-beta; E zsh -c 'echo ${BETA_TOKEN-none}')" "none"; mv $W/bm $H/.config/dotfiles/op-env-vars-beta.txt; cp $W/keep/* $H/.cache/
  eq "a secret of an older login does not outlive a newer one" "$(cd $H/projects-beta; E DOTFILES_PROFILE=beta DOTFILES_PROFILE_APPLIED=$SB DOTFILES_PROFILE_VARS="RETIRED BETA_TOKEN" RETIRED=x zsh -c 'echo "${RETIRED-none} ${BETA_TOKEN:+set}"')" "none set"
  cat > $W/ca.in <<'P'
npm() { :; }; aws() { echo NEW; }; export AWS_ACCOUNT_ID=5; codeartifact_auth gravytrain; echo "@${CODEARTIFACT_AUTH_TOKEN:-none}"
P
  echo FAKE > $H/.cache/codeartifact-token-gravytrain-gravytrain-$SG
  eq "another profile's CodeArtifact token is refused" "$(cd $H/projects-personal; T zsh -i -c ". $W/ca.in" | grep '^@')" "@none"
  cp -R $R $W/v3; rm $W/v3/dot_config/dotfiles/{op-env-vars-beta,git-repos-personal}.txt; render $W/v3 dot_config/dotfiles/env.sh.tmpl > $W/v3.sh
  eq "a list deleted from the repo is not used, though its copy in the home folder stays" "$(cd $H/projects-beta; env -i HOME=$H PATH=/usr/bin:/bin /bin/sh -c ". $W/v3.sh; echo \${BETA_TOKEN-none}") $(render $W/v3 run_onchange_0018-clone-git-repos.sh.tmpl | grep -c 'clone_list.*personal')" "none 0"
  echo FAKE > $H/.cache/codeartifact-token-gravytrain-gravytrain-$SG; echo 'export GH_TOKEN=FAKE' > $H/.cache/op-env-cache-$SG; V='echo "${GH_TOKEN:-none} ${AWS_ACCESS_KEY_ID:-none} ${CODEARTIFACT_AUTH_TOKEN:-none}"'; o="$(cd $H/projects; E zsh -c "$V")"; touch $H/.config/dotfiles/env.sh; o="$o|$(cd $H/projects; E zsh -c "$V")"
  cp -R $R $W/v4; sed 's/aws_profile: beta-aws/aws_profile: kgm/;s/t3_port: 3999/t3_port: 3998/' $R/.chezmoidata/dotfiles.yaml > $W/v4/.chezmoidata/dotfiles.yaml; render $W/v4 dot_config/dotfiles/env.sh.tmpl > $H/.config/dotfiles/env.sh
  eq "logins survive an update of env.sh, but not a change of accounts" "$o|$(cd $H/projects; E zsh -c "$V")" "FAKE key-gravytrain FAKE|FAKE key-gravytrain FAKE|none none none"
  echo x > $H/.cache/op-env-cache; echo x > $H/.cache/op-env-cache-backup-notes; echo x > $H/.cache/aws-login-cache.log; echo x > $H/.cache/op-env-cache-$(st_ personal); HOME=$H PATH=$H/.local/bin:/usr/bin:/bin /bin/bash $W/aip
  eq "the next apply deletes those" "$(ls $H/.cache | grep -c "login-cache\|op-env\|codeart") $(ls $H/.cache | grep -c op-env-cache-personal)" "3 1"
  sed 's/aws_profile: beta-aws/&/;s/t3_port: 3999/t3_port: 3998/;s/git_owner: AW-Commerce, //;s/^    acme: {}/&\
    newone: {}/' $R/.chezmoidata/dotfiles.yaml > $W/v4/.chezmoidata/dotfiles.yaml; render $W/v4 dot_config/dotfiles/env.sh.tmpl > $H/.config/dotfiles/env.sh
  eq "a T3 port, Git owner or new empty profile changes nothing for logins" "$(st_ gravytrain) $(st_ beta)" "$SG $SB"
  eq "separate caches" "$(grep '^@file' $W/login.out | grep login\\\|op-env | cut -c7- | sed "s/\.[0-9a-f]*\$//" | tr '\n' ' ')" "aws-login-cache-beta aws-login-cache-gravytrain aws-login-cache-personal op-env-cache-beta op-env-cache-gravytrain "
  eq "another profile's AWS login is refused" "$(grep -c "belongs to the '.*' profile and this is a '" $W/login.out)" 4
  eq "nothing to log in to is said, not an error" "$(grep -c "has no 1Password entries and no aws_profile" $W/login.out)" 1
  cp $H/.config/dotfiles/op-env-vars-personal.txt $W/pm; echo '  X_TOKEN op://a/b/c' > $H/.config/dotfiles/op-env-vars-personal.txt
  eq "an indented line in a list counts" "$(cd $H/projects-personal; T zsh -i -c '_op_has_entries && echo @yes' | grep '^@') $(E bash $H/.local/bin/dotfiles-env-status | grep -c 1Password.env)" "@yes 1"; cp $W/pm $H/.config/dotfiles/op-env-vars-personal.txt
  eq "reminders only for what the profile has" "$(rm -f $H/.cache/*-*; cd $H/projects-personal; T zsh -i -c 'dotfiles-login-reminder 2>&1' | grep -c Reminder) $(cd $H/projects; T zsh -i -c 'dotfiles-login-reminder 2>&1' | grep -c Reminder)" "0 4" ) > $W/l1 2>&1 &
only k1 && (
  echo "== clone script and project folders"; mkdir $W/kbin; printf '#!/bin/sh\nexit 0\n' > $W/kbin/ssh-add; chmod +x $W/kbin/ssh-add; for r in one two; do git init -q $W/src/$r.git; git -C $W/src/$r.git -c user.name=x -c user.email=x@x -c commit.gpgsign=false commit -q --allow-empty -m x; done
  render $R run_onchange_0018-clone-git-repos.sh.tmpl > $W/clone
  eq "a change of any profile's list re-runs it" "$(cp -R $R $W/rk; echo '# x' >> $W/rk/dot_config/dotfiles/git-repos-personal.txt; render $W/rk run_onchange_0018-clone-git-repos.sh.tmpl | cmp -s - $W/clone && echo same || echo differs)" differs
  mv1(){ rm -rf $W/rm$1; cp -R $R $W/rm$1; printf "$2" > $W/rm$1/dot_config/dotfiles/git-repos.txt; printf "$3" > $W/rm$1/dot_config/dotfiles/git-repos-personal.txt; render $W/rm$1 run_onchange_0018-clone-git-repos.sh.tmpl; }
  eq "moving a repository to another list re-runs it" "$([ "$(mv1 1 'a\n\nb\n' 'c\n')" = "$(mv1 2 'a\n' 'b\n\nc\n')" ] && echo same || echo differs)" differs
  k(){ K=$W/khome$1; mkdir -p $K/.config/dotfiles; echo "file://$W/src/one.git" > $K/.config/dotfiles/git-repos.txt; echo "file://$W/src/two.git" > $K/.config/dotfiles/git-repos-personal.txt; : > $K/.config/dotfiles/beanstalk-github-migrations.txt; }
  go(){ env -i HOME=$K PATH=$W/kbin:/opt/homebrew/bin:/usr/bin:/bin GIT_CONFIG_GLOBAL=/dev/null /bin/bash $W/clone > $K/log 2>&1; echo "rc=$? $(cd $K; ls -d projects*/* 2>/dev/null | tr '\n' ' ')link=$(readlink $K/projects)"; }
  FULL="rc=0 projects-gravytrain/one projects-personal/two projects/one link=projects-gravytrain"
  k 1
  eq "new machine" "$(go)" "$FULL"
  eq "again: nothing cloned twice" "$(go) $(grep -c '^Skipping file' $K/log)" "$FULL 2"; k 2; mkdir -p $K/projects/mine
  eq "existing real ~/projects keeps working, nothing is moved" "$(go) $(grep -c 'mv ~/projects ~/projects-gravytrain' $K/log)" "rc=0 projects-personal/two projects/mine projects/one link= 1"
  mv $K/projects $K/projects-gravytrain
  eq "moved but link forgotten: it is made, nothing cloned twice" "$(go)" "rc=0 projects-gravytrain/mine projects-gravytrain/one projects-personal/two projects/mine projects/one link=projects-gravytrain"
  k 3; mkdir $K/projects; ln -s projects $K/projects-gravytrain
  eq "link the other way round" "$(go)" "rc=0 projects-gravytrain/one projects-personal/two projects/one link="; k 4; mkdir $K/projects $K/projects-gravytrain
  has "two different folders: stops" "$(go) $(cat $K/log)" "are two different folders"; k 5; mkdir $K/projects-personal; ln -s projects-personal $K/projects
  has "~/projects links elsewhere: stops" "$(go) $(cat $K/log)" "projects leads into a folder of the 'personal' profile"; k 6; ln -s nowhere $K/projects
  has "dangling link: stops" "$(go) $(cat $K/log)" "links to nowhere, not"; k 7; mkdir $K/projects-gravytrain; ln -s projects-gravytrain $K/projects-personal
  has "a personal folder linking to the default's: stops before any clone" "$(go) $(cat $K/log)" "link= ~/projects-personal must be a real folder"
  eq "nothing cloned there" "$(ls $K/projects-gravytrain)" ""; k 8; mkdir $K/projects-personal; ln -s projects-personal $K/projects-gravytrain
  has "the default folder linking to a personal one: stops" "$(go) $(cat $K/log)" "projects-gravytrain leads into a folder of the 'personal' profile"; k 9; ln -s projects-personal $K/projects-gravytrain
  has "the same while the personal one is missing" "$(go) $(cat $K/log)" "projects-gravytrain leads into"; k 10; mkdir -p $K/projects-personal/work; ln -s projects-personal/work $K/projects-gravytrain
  has "or to a folder inside it" "$(go) $(cat $K/log)" "projects-gravytrain leads into"; K=$W/khome4
  eq "and clones nothing" "$(ls $K/projects $K/projects-gravytrain | grep -c one)" 0
  for d in projects-gravytrain projects-personal; do git init -q $H/$d/app; done; cd $H
  eq "git helpers and cd-projects follow the profile you are in" "$(T zsh -i -c 'a() { echo "@${PWD##*/projects}" }; _git_all_projects a; cd-projects personal; _git_all_projects a; cd app; cd-projects; a; cd-projects gravytrain; a; cd-projects oops 2>&1 | sed s/^/@/' | grep '^@' | tr '\n' '|')" "@/app|@-personal/app|@-personal|@|@no such profile: oops (there are: acme beta gravytrain personal)|" ) > $W/k1 2>&1 &
only e1 && (
  echo "== one terminal, real .zshrc and nvm, moving between folders"; cp -Rp $H $W/home2; H=$W/home2; PERS="$(own personal 0 personal)"; cp "$NVM_SRC" $H/.nvm/nvm.sh; echo 22 | tee $H/projects/app/.nvmrc > $H/projects-personal/app/.nvmrc
  for v in v22.1.0 v24.1.0; do mkdir -p $H/.nvm/versions/node/$v/bin; printf '#!/bin/bash\necho %s\n' $v > $H/.nvm/versions/node/$v/bin/node; cp $H/.nvm/versions/node/$v/bin/node $H/.nvm/versions/node/$v/bin/npm; done; chmod +x $H/.nvm/versions/node/*/bin/*
  sed 's/^_dotfiles_resolve_profile() {/&\n  echo x >> "$HOME\/calls"/' $H/.config/dotfiles/env.sh > $W/e && cp $W/e $H/.config/dotfiles/env.sh; touch $H/.cache/*-*
  cat > $W/in <<P
show() { print -r -- "\$1 \$(. $W/probe) \$(node)"; }
show start; : > ~/calls; cd ~/projects/app; print -r -- "calls \$(wc -l < ~/calls | tr -d ' ')"; show main
cd ~/projects-personal/app; show personal; (cd ~/projects/app; show subshell); cd ~/projects/app; show back
P
  printf 'cd ~/projects/app; . %s/probe; cd ~/projects-personal/app; . %s/probe\n' $W $W > $W/in2; cd $H/projects-personal/app
  eq "a shell inside a personal terminal, to work and back" "$(T zsh -i -c "zsh -i -c '. $W/in2'" | grep '^@' | tr '\n' '|')" "$MAIN|$PERS|"
  cd $H; T zsh -i -c ". $W/in" > $W/out 2>&1
  eq "start" "$(grep '^start' $W/out)" "start $MAIN v24.1.0"
  eq "default folder" "$(grep '^main @' $W/out)" "main $MAIN v22.1.0"
  eq "personal folder" "$(grep '^personal @' $W/out)" "personal $PERS v22.1.0"
  eq "subshell into a default folder" "$(grep '^subshell' $W/out)" "subshell $MAIN v22.1.0"
  eq "and back" "$(grep '^back' $W/out)" "back $MAIN v22.1.0"
  eq "one message per switch" "$(grep -c 'switched to the' $W/out)" 2; n=$(sed -n 's/^calls //p' $W/out); [ "${n:-99}" -lt 15 ] && eq "hook does not re-trigger itself ($n calls, nvm makes its own)" 1 1 || eq "hook calls" "$n" "<15" ) > $W/e1 2>&1 &
only f1 && (
  echo "== git identity (identity files written by the repo's own script)"; cp -Rp $H $W/home4; H=$W/home4
  G(){ env -i HOME=$H PATH="$PATH" GIT_CONFIG_SYSTEM=/dev/null git "$@"; }
  render $R run_onchange_0025-fetch-git-signing-key.sh.tmpl > $W/identities; E /bin/bash $W/identities 2>/dev/null
  WO=$(sed -n 's/^  default_ssh_owner: *//p' $R/.chezmoidata/dotfiles.yaml); PO=$(awk '/^    personal:/{f=1} f&&/git_owner:/{print $2; exit}' $R/.chezmoidata/dotfiles.yaml); I=$H/.config/git/identities
  id(){ echo "$(G config --file $1 user.email)|$(G config --file $1 user.signingkey)"; }; [ -s "$I/$WO" ] && [ -s "$I/$PO" ] && [ "$(id $I/$WO)" != "$(id $I/$PO)" ] && eq "two different identities exist" 1 1 || eq "identities" "[$WO] [$PO]" "two files"
  repo(){ G init -q $H/$1; [ -z "$2" ] || G -C $H/$1 remote add origin "$2"; }
  who(){ [ -d "$H/$1" ] || { echo missing; return; }; case "$(G -C $H/$1 config user.email)|$(G -C $H/$1 config user.signingkey)" in "$(id $I/$WO)") echo work;; "$(id $I/$PO)") echo personal;; *) echo "?";; esac; }
  repo projects-personal/none; repo projects-personal/other https://github.com/someone-else/x.git; repo projects-personal/workrepo git@github.com:$WO/x.git; repo projects-beta/none; repo projects/none; repo projects/other https://github.com/someone-else/x.git; repo projects/mine git@github.com:$PO/x.git; repo projects-acme/none
  eq "personal folder, no remote or someone else's" "$(who projects-personal/none) $(who projects-personal/other) $(who PROJECTS-personal/none)" "personal personal personal"
  eq "default folder, no remote or someone else's" "$(who projects/none) $(who projects/other) $(who projects-gravytrain/none)" "work work work"
  eq "client without a git_owner" "$(who projects-acme/none)" work
  BO=AW-Commerce
  eq "client folder uses its git_owner" "$(G -C $H/projects-beta/none config --show-origin user.email | cut -f1)" "file:$I/$BO"
  eq "a remote owned by either account decides" "$(who projects-personal/workrepo) $(who projects/mine)" "work personal"
  G -C $H/projects-personal/other -c commit.gpgsign=false commit -q --allow-empty -m x; G -C $H/projects-personal/other worktree add -q $H/.account-profiles/personal/t3/worktrees/w 2>/dev/null; repo .account-profiles/personal/t3/scratch
  eq "a repository inside its T3 data" "$(who .account-profiles/personal/t3/scratch)" personal
  eq "T3 worktrees keep the main repo's identity" "$(who .account-profiles/personal/t3/worktrees/w)" "personal" ) > $W/f1 2>&1 &
only g2 && (
  cp -Rp $H $W/home5; H=$W/home5; PERS="$(own personal 0 personal)"; A="$(own acme)"; B="$(own beta 0 beta)"; printf 'for d in projects/app projects-acme projects-beta projects-personal/app projects-acme projects/app; do cd ~/$d; . %s/probe; done; cd ~/projects-acme; export GITHUB_TOKEN=clientkey; cd ~/projects/app; echo "left=${GITHUB_TOKEN-none}"\n' $W > $W/in3
  cd $H; T zsh -i -c ". $W/in3" > $W/out3 2>&1
  eq "one terminal through all profiles" "$(grep '^@' $W/out3 | tr '\n' '|')" "$MAIN|$A|$B|$PERS|$A|$MAIN|"
  eq "a key set in a client folder does not follow" "$(grep -c "^left=none" $W/out3)" 1
  eq "a terminal in a T3 environment keeps its profile on cd" "$(T $PIN zsh -i -c "cd ~/projects/app; . $W/probe; zsh -i -c 'cd ~/projects-beta; . $W/probe'" | grep '^@\|switched' | tr '\n' '|')" "$PERS|$PERS|"
  AG="perl -e 'chdir shift; exec @ARGV' ~/projects/app zsh $W/probe"; mkdir -p $H/projects-personal/app/sub; cd $H/projects-personal/app
  eq "an agent keeps its account after a cd inside the profile" "$(T zsh -i -c "cd sub; $AG" | grep '^@')" "$PERS"
  DB="PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"; de(){ mkdir -p $H/projects/envrc; echo 'export GH_TOKEN=project EXTRA=project' > $H/projects/envrc/.envrc; (cd $H/projects/envrc && E $DB direnv allow . 2>/dev/null)
    printf 'cd ~/projects/envrc; _direnv_hook; echo "@$GH_TOKEN $EXTRA"; cd ~/projects-acme; _direnv_hook; echo "@${GH_TOKEN-none} ${EXTRA-none} ${DIRENV_DIFF-none}"\n' > $W/in4; cd $H; T zsh -i -c ". $W/in4" | grep '^@' | tr '\n' '|'; }
  dn(){ printf 'cd ~/projects/envrc; _direnv_hook; builtin cd -q ~/projects-acme; zsh -i -c '"'"'echo "@${EXTRA-none} ${GH_TOKEN-none} ${DIRENV_DIFF-none}"'"'"'\n' > $W/in6; cd $H; T zsh -i -c ". $W/in6" | grep '^@' | tr '\n' '|'; }
  da(){ printf '#!/bin/sh\necho "@${EXTRA-none} ${GH_TOKEN-none} ${DIRENV_DIFF-none} ${PWD##*/}"\n' > $H/.local/bin/open; chmod +x $H/.local/bin/open; printf 'cd ~/projects/envrc; _direnv_hook; open; echo "@$EXTRA ${PWD##*/}"\n' > $W/in5; cd $H; T zsh -i -c ". $W/in5" | grep '^@' | tr '\n' '|'; }
  if command -v direnv >/dev/null; then eq "direnv puts no token back in a client folder" "$(de)" "@project project|@none none none|"
  eq "'open' passes on nothing from an .envrc" "$(da)" "@none none none envrc|@project envrc|"
  eq "a new terminal in another profile drops the .envrc of the old one" "$(dn)" "@none none none|"; else eq "direnv installed" no yes; fi
  eq "the prompt starts with the profile, also after a cd" "$(cd $H; T zsh -i -c 'p() { TERM=xterm starship prompt 2>&1 | grep -o "👤 [a-z]*" | sed s/^/@/; }; p; cd ~/projects-acme; p' | grep '^@' | tr '\n' ' ')" "@👤 gravytrain @👤 acme "
  eq "other hooks already see the new profile after a cd" "$(cd $H/projects/app; T zsh -i -c 'h() { echo "@$DOTFILES_PROFILE ${GH_TOKEN-none}" }; chpwd_functions[2]=(h $chpwd_functions[2]); cd ~/projects-acme' | grep '^@')" "@acme none"
  cp -R $R $W/v2; printf 'TABBED_TOKEN\top://x/y/z\n' >> $W/v2/dot_config/dotfiles/op-env-vars-personal.txt; render $W/v2 dot_config/dotfiles/env.sh.tmpl > $W/v2.sh; echo 'op://x/y/z' >> $W/v2/dot_config/dotfiles/op-env-vars-personal.txt
  eq "a name before a tab is dropped too, a line without a name is refused" "$(cd $H/projects-acme; env -i HOME=$H PATH=/usr/bin:/bin DOTFILES_PROFILE_APPLIED=$SP TABBED_TOKEN=x AWS_VAULT=x zsh -f -c ". $W/v2.sh; echo \"\${TABBED_TOKEN-}\${AWS_VAULT-}none\"" 2>&1) $(render $W/v2 dot_config/dotfiles/env.sh.tmpl 2>&1 >/dev/null | grep -c 'does not start with a variable name')" "none 1"
 ) > $W/g2 2>&1 &
only g3 && (
  bad(){ mkdir -p $W/bad.$2; cp -R $R/. $W/bad.$2; sed "$1" $R/.chezmoidata/dotfiles.yaml > $W/bad.$2/.chezmoidata/dotfiles.yaml; cmp -s $R/.chezmoidata/dotfiles.yaml $W/bad.$2/.chezmoidata/dotfiles.yaml && echo UNCHANGED; render $W/bad.$2 dot_config/dotfiles/env.sh.tmpl 2>&1 >/dev/null | grep -c "$3"; }
  eq "mistakes in the list stop the apply" "$(bad 's/^  default: gravytrain/  default: nope/' 1 'not in profiles.list') $(bad 's/git_owner: AW-Commerce/git_owner: nope/' 2 'not in git.ssh_accounts') $(bad 's/^    acme:/    Acme:/' 3 'use lower-case') $(bad 's/^    acme: {}/    acme:/' 4 'must be a map') $(bad 's/^    acme: {}/    acme: {logins: true}/' 5 'not a known setting') $(bad 's/^    acme: {}/    acme: {t3_port: 3999}/' 6 'is in both') $(bad 's/^    acme: {}/    acme: {aws_profile: gravytrain}/' 7 'is in both') $(bad 's/t3_port: 3999/t3_port: 3773/' 8 'must be a port') $(bad 's/t3_port: 3999/t3_port: 99999/' 9 'must be a port') $(bad 's/, op_vault_id: BETAVAULT//' 10 'together, or neither') $(bad 's/^  default: gravytrain/  other: {}\n&/' 11 'belong under profiles.list') $(bad 's/^      aws_profile: gravytrain/&\n      t3_port: 4000/' 12 'the default profile uses') $(bad 's/op_account_id: BETAACC/op_account_id: "a b"/' 13 'not a valid value') $(bad 's/env: KGM_CODEARTIFACT_AUTH_TOKEN/env: KGM_TOKEN/' 14 'must end in') $(bad 's/^    acme: {}/    acme: {t3_tailscale_port: 8444}/' 15 'needs a t3_port') $(bad 's/t3_port: 3999/&, t3_tailscale_port: 8443/' 16 'is in both') $(bad 's/t3_port: 3999/&, t3_tailscale_port: 443/' 17 'must be a port')" "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1" ) > $W/g3 2>&1 &
only g5 && (
  echo "== AWS keys in ~/.aws/credentials"; cp -Rp $H $W/homea; H=$W/homea; printf 'echo "@$DOTFILES_PROFILE ${AWS_SHARED_CREDENTIALS_FILE-normal}"; [ "${AWS_SHARED_CREDENTIALS_FILE-}" = "${AWS_CREDENTIAL_PROFILES_FILE-}" ] || echo "@differ"\n' > $W/aw
  eq "only the default profile falls back to them" "$(cd $H/projects/app; T zsh -i -c ". $W/aw; cd ~/projects-personal; . $W/aw; bash $W/aw; cd ~/projects; . $W/aw" | grep '^@' | sed "s#$H/##" | tr '\n' '|')$(cd $H/projects/app; E AWS_SHARED_CREDENTIALS_FILE=$H/.account-profiles/personal/aws/credentials AWS_CREDENTIAL_PROFILES_FILE=$H/.account-profiles/personal/aws/credentials zsh $W/aw)" "@gravytrain normal|@personal .account-profiles/personal/aws/credentials|@personal .account-profiles/personal/aws/credentials|@gravytrain normal|@gravytrain normal" ) > $W/g5 2>&1 &
only g4 && (
  echo "== changed lists"; mkdir $W/wsl; printf '#!/bin/sh\necho "@${OP_ACCOUNT-none} ${WSLENV-none}"\n' > $W/wsl/op.exe; chmod +x $W/wsl/op.exe; render $R dot_local/bin/executable_op.tmpl --override-data '{"chezmoi":{"os":"linux","kernel":{"osrelease":"microsoft"}}}' | sed 's/^_wsl_exe_wait_ready op.exe/:/' > $W/wsl/op
  eq "WSL: a profile's own 1Password account reaches Windows, also without a general one" "$(env -i PATH=$W/wsl:/usr/bin:/bin OP_ACCOUNT=ACC /bin/bash $W/wsl/op; mkdir -p $W/noacc/.config/dotfiles; cp -R $R $W/rnoacc; sed -i "" "/^      op_[a-z]*_id:/d" $W/rnoacc/.chezmoidata/dotfiles.yaml; render $W/rnoacc dot_config/dotfiles/env.sh.tmpl --override-data '{"chezmoi":{"os":"linux","kernel":{"osrelease":"microsoft"}}}' > $W/noacc/.config/dotfiles/env.sh; env -i HOME=$W/noacc PATH=$W/wsl:/usr/bin:/bin /bin/bash $W/wsl/op)" "@ACC OP_ACCOUNT
@none none"; cp -R $R $W/r4; R=$W/r4; v(){ rm -rf $W/v; cp -R $R $W/v; sed "$1" $R/dot_config/dotfiles/$2 > $W/v/dot_config/dotfiles/$2; cmp -s $R/dot_config/dotfiles/$2 $W/v/dot_config/dotfiles/$2 && echo UNCHANGED; cp -Rp $H $W/vhome$3; render $W/v dot_config/dotfiles/env.sh.tmpl > $W/vhome$3/.config/dotfiles/env.sh; }
  printf '#!/bin/sh\necho "@$*"\n' > $W/wsl/aws-vault.exe; chmod +x $W/wsl/aws-vault.exe
  WO='{"chezmoi":{"os":"linux","kernel":{"osrelease":"microsoft"}}}'; for x in op aws-vault; do render $R dot_local/bin/executable_$x.tmpl --override-data "$WO" | sed "s/^_wsl_exe_wait_ready .*/:/" > $W/wsl/$x; done
  cp -Rp $H $W/homew; render $R dot_config/dotfiles/env.sh.tmpl --override-data "$WO" > $W/homew/.config/dotfiles/env.sh
  bare(){ (cd $W/homew/$1 && shift && env -i HOME=$W/homew PATH=$W/wsl:/usr/bin:/bin /bin/bash "$@"); }
  eq "WSL, started without any environment: aws-vault opens the folder's vault" "$(bare projects-beta $W/wsl/aws-vault list; bare projects $W/wsl/aws-vault list; bare projects-acme $W/wsl/aws-vault list)" "@--op-desktop-account-id=BETAACC --op-vault-id=BETAVAULT list
@list
@list"
  eq "and op uses the folder's account" "$(bare projects-beta $W/wsl/op; bare projects $W/wsl/op | sed "s/$(echo $IDS_MAIN | cut -c1-26)/main/")" "@BETAACC OP_ACCOUNT
@main OP_ACCOUNT"
  sts(){ rm -rf $W/rs; cp -R $R $W/rs; sed -i '' "$1" $W/rs/.chezmoidata/dotfiles.yaml; render $W/rs dot_config/dotfiles/env.sh.tmpl | sed -n 's/^ *_stamp="\([^"]*\)".*/\1/p'; }
  changed(){ sts "$1" | sort > $W/st1; comm -13 $W/st0 $W/st1 | cut -d. -f1 | tr '\n' ' '; }; sts '' | sort > $W/st0
  M1="$(echo $IDS_MAIN | cut -c1-26)"; M2="$(echo $IDS_MAIN | cut -c53-)"
  eq "another default account or vault retires the logins of exactly the profiles that use it" "$(wc -l < $W/st0 | tr -d ' ') $(changed "s/$M1/NEWACC/")| $(changed "s/$M2/NEWVAULT/")| $(changed s/BETAVAULT/NEWVAULT/)" "4 acme gravytrain | acme gravytrain | beta "
  eq "a profile's own account works without a default one" "$(render $W/rnoacc dot_config/dotfiles/env.sh.tmpl > $W/noacc/env.sh; for d in beta acme; do (cd $H/projects-$d; env -i HOME=$H PATH=/usr/bin:/bin /bin/bash -c ". $W/noacc/env.sh; echo \"\${OP_ACCOUNT-none} \${AWS_VAULT_OP_VAULT_ID-none}\""); done)" "BETAACC BETAVAULT
none none"
  mkdir -p $W/{broken,empty,cut,failing}/.config/dotfiles; echo 'if' > $W/broken/.config/dotfiles/env.sh; : > $W/empty/.config/dotfiles/env.sh
  sed '/^_dotfiles_apply_profile$/d' $W/homew/.config/dotfiles/env.sh > $W/cut/.config/dotfiles/env.sh; echo 'echo diagnostic; return 1' > $W/failing/.config/dotfiles/env.sh
  eq "WSL: env.sh missing, broken, empty, cut short or failing: neither runs, whatever was inherited" "$(for h in nowhere broken empty cut failing; do for x in op aws-vault; do env -i HOME=$W/$h PATH=$W/wsl:/usr/bin:/bin DOTFILES_PROFILE=gravytrain DOTFILES_PROFILE_APPLIED=$SG $PIN /bin/bash $W/wsl/$x list 2>&1 | grep -c -e '^@' -e "Run 'chezmoi apply'"; env -i HOME=$W/$h PATH=$W/wsl:/usr/bin:/bin DOTFILES_PROFILE=gravytrain DOTFILES_PROFILE_APPLIED=$SG $PIN /bin/bash $W/wsl/$x list 2>/dev/null; echo "rc=$?"; done; done | tr '\n' ' ')" "$(for i in 1 2 3 4 5 6 7 8 9 10; do printf '1 rc=1 '; done)"
  mkdir -p $W/homew/.local/bin; for x in op aws-vault; do printf '#!/bin/sh\necho "@other"\n' > $W/homew/.local/bin/$x.exe; chmod +x $W/homew/.local/bin/$x.exe; done
  eq "WSL: env.sh does not change which program runs, nor eat its input" "$(bare projects-beta $W/wsl/op | cut -c1-8; bare projects-beta $W/wsl/aws-vault | cut -c1-8; printf '#!/bin/sh\ncat\n' > $W/wsl/op.exe; echo in | bare projects-beta $W/wsl/op)" "@BETAACC
@--op-de
in"
  echo 'echo "@${DOTFILES_SSH_USE_LOCAL_AGENT-none} ${SSH_AUTH_SOCK##*/}"' > $W/la
  eq "ssh-login's agent does not follow into another profile" "$(L=DOTFILES_SSH_USE_LOCAL_AGENT=1; cd $H/projects; E $L bash $W/la; cd $H/projects-personal; E $L bash $W/la; E $L zsh $W/la; cd $H; E $PIN $L zsh $W/la; T zsh -i -c "export $L; cd ~/projects-personal; . $W/la; cd ~/projects; . $W/la" | grep '^@')" "@1 local-agent.sock
@none agent.sock
@none agent.sock
@none agent.sock
@none agent.sock
@none agent.sock"
  eq "WSL: the same" "$(cd $W/homew/projects-personal; env -i HOME=$W/homew PATH=/usr/bin:/bin DOTFILES_SSH_USE_LOCAL_AGENT=1 SSH_AUTH_SOCK=x /bin/bash -c ". ~/.config/dotfiles/env.sh; . $W/la")" "@none "
  has "ssh-login only in the default profile" "$(cd $H; T zsh -i -c 'cd ~/projects-personal; ssh-login; echo "rc=$?"' | tail -2)" "uses the 1Password agent directly.
rc=1"
  v 's#op://Beta/x/#op://Beta/y/#' op-env-vars-beta.txt 1; H=$W/vhome1
  eq "another 1Password item under the same name: the old secret is not inherited" "$(cd $H/projects-beta; E $(as beta) BETA_TOKEN=old DOTFILES_PROFILE_VARS=BETA_TOKEN zsh -c 'echo "${BETA_TOKEN:-none}"')" none
  sed -i '' '/^GH_TOKEN/d' $R/dot_config/dotfiles/op-env-vars-beta.txt; v '/^GH_TOKEN/d' op-env-vars.txt 2; H=$W/vhome2
  eq "GH_TOKEN is dropped even if no list has it" "$(cd $H/projects-personal; E DOTFILES_PROFILE_APPLIED=gravytrain.x GH_TOKEN=x zsh -c 'echo "${GH_TOKEN-none}"')" none ) > $W/g4 2>&1 &
only m1 && (
  echo "== scripts/move-project-folders.sh"
  H=$W/homem; hist=$H/.claude/projects; mkdir -p $W/mbin $H/{projects/app,projects/memo,projects-other/x,personal/site}
  printf '#!/bin/sh\n[ ! -e %s/claude-runs ] || echo /x/claude\n' $W > $W/mbin/ps; chmod +x $W/mbin/ps
  k(){ printf %s "$H/$1" | sed 's/[^A-Za-z0-9]/-/g'; }
  session(){ mkdir -p "$hist/$(k $1)"; echo "{\"cwd\":\"$H/$1\",\"x\":1}" > "$hist/$(k $1)/s.jsonl"; }
  for d in projects projects/app projects-other/x personal/site; do session $d; done
  for d in projects/memo projects/gone; do mkdir -p $hist/$(k $d)/memory; echo note > $hist/$(k $d)/memory/MEMORY.md; done
  mv_(){ HOME=$H PATH=$W/mbin:$PATH /bin/bash $R/scripts/move-project-folders.sh "$@" 2>&1; echo "rc=$?"; }
  list(){ (cd $H; find . ! -name .DS_Store | sort | while read -r f; do echo "$f $(readlink "$f")"; done; find . -type f -exec cat {} +) | md5; }
  names(){ ls $1 | sed "s/^$(k '')//" | tr '\n' ' '; }
  before=$(list)
  has "without --go it only shows" "$(mv_ $H/projects gravytrain)" "Nothing was changed. Add --go to do this.
rc=0"
  has "an unknown profile: refused" "$(mv_ $H/projects oops --go)" "no such profile: oops"
  has "a folder elsewhere: refused" "$(mv_ $H/projects/app personal --go)" "is not directly in your home folder"
  touch $W/claude-runs
  has "Claude still running: refused" "$(mv_ $H/projects gravytrain --go)" "Claude Code is running"; rm $W/claude-runs
  printf '#!/bin/sh\necho /x/claude; exec /usr/bin/seq 100000\n' > $W/mbin/ps.long; chmod +x $W/mbin/ps.long; mv $W/mbin/ps $W/mbin/ps.short; mv $W/mbin/ps.long $W/mbin/ps
  has "the same among many programs" "$(mv_ $H/projects gravytrain --go)" "Claude Code is running"; mv $W/mbin/ps.short $W/mbin/ps
  (cd $H/projects/app && exec sleep 60) 2>/dev/null & sleep 1
  has "a program still in the folder: refused" "$(mv_ $H/projects gravytrain --go)" "$! $H/projects/app"; kill $!; wait $! 2>/dev/null
  mkdir -p $H/projects-gravytrain/x
  has "both folders exist: refused" "$(mv_ $H/projects gravytrain --go)" "Merge them by hand first"; rmdir $H/projects-gravytrain/x $H/projects-gravytrain
  eq "none of these changed anything" "$(list)" "$before"
  mkdir $H/projects-gravytrain # as an apply may have made it
  has "moved, with what is unclear left alone" "$(mv_ $H/projects/ gravytrain --go | grep 'left alone\|rc=' | tr '\n' ' ')" "which folder it is of: $hist/$(k projects/gone) rc=0"
  eq "the folder and its link" "$(readlink $H/projects) $(names $H/projects-gravytrain/)" "projects-gravytrain app memo "
  eq "history moved along, that of other folders not" "$(names $hist)" "personal-site projects-gone projects-gravytrain projects-gravytrain-app projects-gravytrain-memo projects-other-x "
  after=$(list); mv_ $H/projects gravytrain --go >/dev/null
  eq "again: nothing left to do" "$(list)" "$after"
  rm $H/projects; session projects/app; rm -r $hist/$(k projects-gravytrain/app); mv_ $H/projects gravytrain --go >/dev/null
  eq "after an interruption: finished" "$(list)" "$after"
  session projects/app
  has "history at both names: said, and both stay" "$(mv_ $H/projects gravytrain --go) $(names $hist)" "projects-app projects-gone projects-gravytrain projects-gravytrain-app"
  own=$H/.account-profiles/personal/claude/projects/$(k projects-personal/site); mkdir -p $own
  has "the other profile has a different history there: said, and both stay" "$(mv_ $H/personal personal --go) $(names $hist)" "rc=1 personal-site "; rmdir $own; mkdir -p $own.partial/junk; mv_ $H/personal personal --go >/dev/null
  eq "another profile gets a copy for its own Claude" "$(readlink $H/personal) $(cd $H/.account-profiles/personal/claude/projects; find . -type f | sed "s/$(k '')//") $(cmp $H/.account-profiles/personal/claude/projects/*/s.jsonl $hist/$(k projects-personal/site)/s.jsonl && echo same)" "projects-personal ./projects-personal-site/s.jsonl same"
  session personal/site; mv $hist/$(k projects-personal/site) $W/sitehist; cp $hist/$(k personal/site)/s.jsonl $own/
  eq "a finished copy does not stand in the way of the rest" "$(mv_ $H/personal personal --go | tail -1) $(names $hist | grep -c ' projects-personal-site ')" "rc=0 1"
  H=$W/homem2; hist=$H/.claude/projects; mkdir -p $H/Projects/personal-site $H/projects-personal/site; session Projects/app; session Projects/personal-site
  mkdir -p $H/Projects/personal-memo $H/projects-personal/memo $hist/$(k Projects/personal-memo)/memory
  mkdir -p $H/x; echo "{\"cwd\":\"$H/projects-personal/site\"}" > $hist/$(k Projects/personal-site)/other.jsonl
  eq "history shared with a folder elsewhere, sessions or only a memory: left alone" "$(mv_ $H/projects gravytrain --go | grep -c 'left alone, it belongs to a folder elsewhere too: .*Projects-personal-\(site\|memo\)$')" 2
  eq "a folder with a capital: its history comes along" "$(ls $H | tr '\n' ' ')$(names $hist)" "Projects projects-gravytrain projects-personal x Projects-personal-memo Projects-personal-site projects-gravytrain-app "
) > $W/m1 2>&1 &
wait; { cat $W/r0; echo "== which account each shell gets"; cat $W/c? $W/d1; echo "== agents and apps"; cat $W/d2 $W/o1 $W/y1 $W/t1 $W/l1 $W/k1 $W/m1 $W/e1 $W/g? $W/f1; } 2>/dev/null | tee $W/all
if grep -q FAIL $W/all || { [ -z "$ONLY" ] && [ "$(grep -c '  ok ' $W/all)" -ne 211 ]; }; then echo "RESULT: FAIL ($(grep -c '  ok ' $W/all) ok)"; exit 1; else echo "RESULT: PASS ($(grep -c '  ok ' $W/all) ok)"; fi
