#!/usr/bin/env fish
#
# Fish smoke tests. Run with --no-config so nothing here can accidentally
# depend on a personal config.fish:
#
#     fish --no-config tests/fish/smoke.fish
#
# The discovery tests go further and build a throwaway Fisher-shaped install
# under $XDG_CONFIG_HOME, so "the package works" means "the files land where
# Fisher puts them and Fish autoloads them from there".
#

# A UTF-8 locale, or the prompt's chevron comes back as two bytes of mojibake
# and the assertions below compare mangled output. Everything else here is
# deliberately at the mercy of the caller's environment — a package should
# behave the way it does for a person — but text encoding is not something a
# test should be guessing at.
for candidate in C.UTF-8 en_US.UTF-8
    if locale -a 2>/dev/null | string match --quiet --entire -- $candidate
        set -gx LC_ALL $candidate
        break
    end
end

set -g ROOT (path resolve (status dirname)/../..)
set -g FISH (status fish-path)
set -g PASS 0
set -g FAIL 0

function ok
    set -g PASS (math $PASS + 1)
    echo "  ok    $argv[1]"
end

function bad
    set -g FAIL (math $FAIL + 1)
    echo "  FAIL  $argv[1]" >&2
    set -q argv[2]; and echo "        $argv[2]" >&2
    # Succeed, like ok does. The inverted checks below are written
    # `cond; and bad ...` / `or ok ...`, and a failing bad would let the
    # trailing `or` fire too — printing FAIL and then a contradictory ok, and
    # counting the case as passed.
    return 0
end

function eq -a desc expected actual
    test "$expected" = "$actual"; and ok $desc; or bad $desc "expected [$expected], got [$actual]"
end

function has -a desc needle haystack
    string match --quiet "*$needle*" -- "$haystack"; and ok $desc
    or bad $desc "[$haystack] does not contain [$needle]"
end

function group
    echo
    echo $argv[1]
end

#
# 1. Package layout — what Fisher will actually copy.
#
group "Fisher package layout"
for d in functions conf.d completions
    test -d $ROOT/$d; and ok "$d/ exists at the repository root"
    or bad "$d/ is missing from the repository root"
end
test -d $ROOT/fish; and bad "there is a fish/ directory — the package must live at the root"
or ok "there is no fish/ directory to confuse Fisher"

# conf.d runs on every interactive start, so what lives there is deliberate and
# enumerated: the abbreviations, which cannot exist any other way. A second file
# has to be added here before it is allowed.
set -l confd (path basename $ROOT/conf.d/*.fish)
eq "conf.d/ holds only what must run at startup" "coreutils.fish git-alias.fish kubectl.fish" (string join ' ' $confd)

for f in $confd
    set -l offenders (string match --regex --invert '^\s*(#|$|if status is-interactive|end|abbr --add )' <$ROOT/conf.d/$f)
    eq "conf.d/$f only declares abbreviations" "" (string join ' ' $offenders)
end

# One public function per file, named after the file.
for file in $ROOT/functions/*.fish
    set -l name (path basename $file | string replace -r '\.fish$' '')
    if string match --quiet --regex "(?m)^function\s+$name(\s|\$)" -- (cat $file | string collect)
        ok "functions/$name.fish defines $name"
    else
        bad "functions/$name.fish does not define a function called $name"
    end
end

#
# 2. Discovery through a throwaway Fisher-shaped install.
#
group "autoloading from a Fisher-shaped install"
set -l sandbox (mktemp -d)
mkdir -p $sandbox/config/fish $sandbox/data $sandbox/home
cp -R $ROOT/functions $ROOT/conf.d $ROOT/completions $sandbox/config/fish/
test -f $sandbox/config/fish/config.fish; and bad "the sandbox has a config.fish"
or ok "the sandbox has no config.fish at all"

# Deliberately *not* --no-config: that empties $fish_function_path, and
# autoloading from the installed layout is exactly what is under test. The
# sandbox has no config.fish, but the machine's own fish prefix may still ship
# vendor conf.d snippets, so these captures read stdout only and the stderr
# assertions below match on a substring.
set -l isolated env XDG_CONFIG_HOME=$sandbox/config XDG_DATA_HOME=$sandbox/data HOME=$sandbox/home $FISH

set -l out ($isolated --command '
    for f in fish_prompt dns_records et _shell_terminal_reset
        functions --query $f; or echo "not discoverable: $f"
    end' 2>/dev/null | string collect)
eq "every packaged function is discoverable without sourcing anything" "" "$out"

set out ($isolated --command 'functions fish_prompt' 2>/dev/null | string collect)
has "the installed fish_prompt is ours, not Fish's default" "Pure-like" "$out"

#
# 3. The prompt.
#
group "prompt"
set out ($isolated --command 'set USER tester; function prompt_hostname; echo atlas-ce81f1f3f3d5; end; fish_prompt' 2>/dev/null | string collect)
has "prompt identifies the user and full short hostname" "tester@atlas-ce81f1f3f3d5 " "$out"
set out ($isolated --command 'cd $HOME; true; fish_prompt' 2>/dev/null | cat -v | string collect)
has "success prompt is magenta" '^[[35m' "$out"
has "success prompt shows the directory in blue" '^[[34m~' "$out"

# The chevron is compared without `cat -v`. What that renders a multi-byte
# character as depends on the locale — in a UTF-8 one macOS passes ❯ through
# and escapes only the byte in the middle that is not printable on its own,
# so a byte-level expectation is wrong on exactly the machines it matters on.
set -l raw ($isolated --command 'cd $HOME; true; fish_prompt' 2>/dev/null | string collect)
has "success prompt ends in a chevron" '❯' "$raw"

set out ($isolated --command 'cd $HOME; false; fish_prompt' 2>/dev/null | cat -v | string collect)
has "failure prompt is red" '^[[31m' "$out"

set out ($isolated --command 'cd /; true; fish_prompt' 2>/dev/null | cat -v | string collect)
has "the prompt renders at the filesystem root" '^[[34m/' "$out"

# Two lines of prompt plus the leading blank separator line.
set out ($isolated --command 'cd $HOME; true; fish_prompt' 2>/dev/null | string collect --no-trim-newlines | string split \n)
eq "the prompt starts with a blank line" "" "$out[1]"
eq "the prompt is three lines: blank, directory, chevron" "3" (count $out)

#
# 4. Behaviour of the packaged functions.
#
group "command behaviour"
$isolated --command 'dns_records' >/dev/null 2>&1
eq "dns_records without an argument exits 2" "2" "$status"

set -l nopath (mktemp -d)
env XDG_CONFIG_HOME=$sandbox/config XDG_DATA_HOME=$sandbox/data HOME=$sandbox/home PATH=$nopath \
    $FISH --command 'dns_records example.com' >/dev/null 2>&1
eq "dns_records without dig exits 127" "127" "$status"
rm -rf $nopath

set -l fakebin (mktemp -d)
printf '#!/bin/sh\nexit 42\n' > $fakebin/et
chmod +x $fakebin/et
env XDG_CONFIG_HOME=$sandbox/config XDG_DATA_HOME=$sandbox/data HOME=$sandbox/home PATH=$fakebin:$PATH \
    $FISH --command 'et --whatever' >/dev/null 2>&1
eq "et forwards the exit status of the real et" "42" "$status"

set out (env XDG_CONFIG_HOME=$sandbox/config XDG_DATA_HOME=$sandbox/data HOME=$sandbox/home PATH=$fakebin:$PATH \
    $FISH --command 'et --whatever' 2>/dev/null | cat -v | string collect)
eq "et resets the terminal before and after" \
   '^[[?1049l^[[?1047l^[[?47l^[[?1l^[[?1000l^[[?1002l^[[?1003l^[[?1006l^[[?1007l^[[?1049l^[[?1047l^[[?47l^[[?1l^[[?1000l^[[?1002l^[[?1003l^[[?1006l^[[?1007l' \
   "$out"
rm -rf $fakebin

#
# shell-plugins-help lists every shortcut, and only those.
#
group "shell-plugins-help"
set -l listed (string replace --regex -- '\t.*' '' <$ROOT/functions/shell-plugins-help.tsv)
set -l defined (cat $ROOT/conf.d/*.fish | string replace --regex --filter -- "^\s*abbr --add '?([^' ]+)'? .*" '$1')
# ls is Fish's own function, which already colours a terminal.
set -a defined ls (path basename $ROOT/functions/*.fish | string replace --regex -- '\.fish$' '' \
    | string match --regex --invert -- '^(_.*|dns_records|et|fish_prompt|shell-plugins-help)$')
set -l only_listed
for n in $listed
    contains -- $n $defined; or set -a only_listed $n
end
set -l only_defined
for n in $defined
    contains -- $n $listed; or set -a only_defined $n
end
eq "every listed shortcut is defined" "" (string join ' ' $only_listed)
eq "every shortcut is listed" "" (string join ' ' $only_defined)
set -l out (env XDG_CONFIG_HOME=$sandbox/config XDG_DATA_HOME=$sandbox/data HOME=$sandbox/home \
    $FISH --command shell-plugins-help)
has "shell-plugins-help prints a shortcut and what it does" "gupf  " (string join ' ' -- $out)
eq "and one line a shortcut" (count $listed) (count $out)

rm -rf $sandbox

echo
echo "fish: $PASS passed, $FAIL failed"
test $FAIL -eq 0
