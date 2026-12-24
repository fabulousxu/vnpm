"""Run the emitted callback in isolated shells and compare its complete input and output."""

from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from check_cli import Case, fixture, snapshot, worker_count
from reference import BIN, export_reference, isolated_env, reference_command
from test_ports import guard

# Keep the inner process streams even when the emitted callback redirects stderr.
# The private PATH has no other npm. A second invocation is an observable error.
WRAPPER = r"""#!/bin/bash
set -eu
if [[ -e $RECORD/argv ]]; then
  echo duplicate > "$RECORD/duplicate"
  exit 111
fi
printf '%s\0' "$COMP_CWORD" "$COMP_LINE" "$COMP_POINT" "${COMP_FISH-unset}" "$@" > "$RECORD/argv"
readarray -d '' -t command < "$ENTRY"
status=0
"${command[@]}" "$@" > "$RECORD/stdout" 2> "$RECORD/stderr" || status=$?
printf '%s\n' "$status" > "$RECORD/status"
/bin/cat "$RECORD/stdout"
/bin/cat "$RECORD/stderr" >&2
exit "$status"
"""

BASH = r"""
set -e
source "$ASSET"
complete -p npm > "$RECORD/registration"
COMP_WORDS=("$@")
COMP_LINE=$LINE
COMP_CWORD=$INDEX
COMP_POINT=$POINT
if [[ $HELPERS == yes ]]; then
  _get_comp_words_by_ref () {
    printf '%s\0' "$@" > "$RECORD/get"
    words=("${COMP_WORDS[@]}")
    cword=$COMP_CWORD
  }
  __ltrim_colon_completions () {
    printf '%s\0' "$@" > "$RECORD/trim"
  }
fi
before=$IFS
_npm_completion
[[ $before == "$IFS" ]]
if (( ${#COMPREPLY[@]} )); then
  printf '%s\0' "${COMPREPLY[@]}"
fi
"""

FISH = r"""
# Fish supplies the line and cursor through its completion builtins.
# Use an explicit local adapter for npm's COMP_FISH protocol.
set -g fish_complete_path
function __test_npm
    set -l prior (commandline -opc)
    set -lx COMP_CWORD (count $prior)
    set -lx COMP_LINE (commandline -cp)
    # The test cursor is always at the end. In a non-interactive
    # complete -C callback, commandline -C has no live reader.
    set -lx COMP_POINT (string length -- "$COMP_LINE")
    set -lx COMP_FISH true
    set -l word (commandline -ct)
    command npm completion -- $prior "$word"
end
complete -c npm -f -a '(__test_npm)'
complete -C "$LINE"
"""

# Launch a real Zsh line editor on a private terminal. Only the fixed
# words in cases() are typed. Tab runs completion, Ctrl-X records the
# editor buffer and exits without submitting the command.
ZSH_RC = r"""
unsetopt BEEP AUTO_LIST LIST_BEEP PROMPT_SP PROMPT_CR
setopt NO_GLOBAL_RCS
PS1='READY'
RPS1=''
bindkey -e
if [[ $STYLE == compdef ]]; then
  autoload -Uz compinit
  compinit -D || exit 8
fi
source "$ASSET" || exit 9
if [[ $STYLE == compdef ]]; then
  print -r -- "$_comps[npm]" > "$RECORD/registration"
else
  compctl -L npm > "$RECORD/registration"
  # Ask the same shell for its one-based, internally encoded cursor
  # position on an equal-width control line. Keep npm's callback intact.
  position_only () {
    local p
    read -ln p
    print -r -- "$p" > "$RECORD/point"
    reply=()
  }
  compctl -K position_only npt
  bindkey '^U' kill-whole-line
fi
save_buffer () {
  printf '%s\0%d\n' "$BUFFER" "$CURSOR" > "$RECORD/buffer"
  print -rn -- 'FINISHED'
  exit 0
}
zle -N save_buffer
bindkey '^X' save_buffer
"""

ZSH_DRIVER = r"""
zmodload zsh/zpty || exit 2
zpty editor 'exec "$REAL_ZSH" -di' || exit 3
zpty -r editor intro '*READY*' || { print -r -- "$intro"; exit 4; }
if [[ $STYLE == compctl ]]; then
  zpty -w -n editor "npt${LINE#npm}"$'\t\025' || exit 5
fi
zpty -w -n editor "$LINE"$'\t\030' || exit 5
zpty -r editor answer '*FINISHED*' || { print -r -- "$answer"; exit 6; }
zpty -d editor
print -rn -- "${intro}${answer}"
"""

SCRIPTS = {"test:unit": "echo tests", "test:other": "echo other", "build": "echo build",
           "build-app": "echo compile", "sp ace": "echo two words", "πalpha": "echo test", "测试": "echo test", "a🍋": "fruit",
           "a😀": "x" * 28 + "🚀", "a🚀": "y" * 29 + "😀"}


def cases():
    return [
        ["npm", "conf"], ["npm", "ins"], ["npm", "pkg", "g"], ["npm", "install", "--save"],
        ["npm", "run", "test:"], ["npm", "run", "bu"], ["npm", "run", "sp"],
        ["npm", "run", "π"], ["npm", "run", "a"], ["npm", "run", ""],
        ["npm", "help", "ins"], ["npm", "run", "none"],
        ["npm", "run", "测"], ["npm", "run", "a😀"], ["npm", "run", "a🚀"], ["npm", "run", "a🍋"],
    ]


def programs(npm, binary):
    ref = reference_command(npm, ["completion"])
    node = shutil.which(ref[0])
    if not node:
        raise SystemExit("node required for shell integration")
    return [[node, *ref[1:]], [binary]]


def environment(root, setup, words, exe, entry):
    line = " ".join(words)
    env = {"RECORD":"{BASE}/trace", "ASSET":"{BASE}/completion.sh", "ENTRY":str(entry),
           "LINE":line, "INDEX":str(len(words)-1), "POINT":str(len(line.encode("utf-16-le"))//2),
           "HELPERS":"yes" if setup == "bash-helpers" else "no", "LANG":"C.UTF-8",
           "TERM":"dumb", "PATH":"{BASE}/bin", "XDG_CONFIG_HOME":"{BASE}/home/.config",
           "XDG_DATA_HOME":"{BASE}/home/.local/share", "XDG_CACHE_HOME":"{BASE}/home/.cache"}
    files = {"project/package.json": json.dumps({"name":"fixture","version":"1.0.0","scripts":SCRIPTS}),
             "bin/npm":WRAPPER}
    root.mkdir()
    entry.write_bytes(b"".join(str(arg).encode()+b"\0" for arg in exe))
    return fixture(Case([], dirs=("trace",), files=files, executable=("bin/npm",), env=env), root, isolated_env)


def invoke(argv, cwd, env):
    p = subprocess.run(guard([],argv), cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                       capture_output=True, timeout=40)
    return p.returncode, p.stdout, p.stderr


def check_display(setup, words, trace, display):
    if setup.startswith("bash"):
        registration = (trace/"registration").read_bytes()
        if registration != b"complete -o default -F _npm_completion npm\n":
            raise AssertionError((setup, registration))
        if setup == "bash-helpers":
            expected = b"-n\0=\0-n\0@\0-n\0:\0-w\0words\0-i\0cword\0"
            if (trace/"get").read_bytes() != expected or (trace/"trim").read_bytes() != words[-1].encode()+b"\0":
                raise AssertionError((setup,words,"completion helper arguments"))
        if words == ["npm","run","bu"] and display != b"build\0build-app\0":
            raise AssertionError((setup,words,display))
    elif setup == "fish":
        if words == ["npm","run","test:"] and display != b"test:other\techo other\ntest:unit\techo tests\n":
            raise AssertionError((setup,words,display))
    elif setup.startswith("zsh-"):
        registration = b"_npm_completion\n" if setup=="zsh-compdef" else b"compctl -K _npm_completion npm\n"
        if (trace/"registration").read_bytes() != registration:
            raise AssertionError((setup, words, (trace/"registration").read_bytes()))
        buffer = (trace/"buffer").read_bytes()
        expected = {"npm conf": b"npm config \x0011\n", "npm run bu": b"npm run build\x0013\n",
                    "npm run none": b"npm run none\x0012\n"}
        line = " ".join(words)
        if line in expected and buffer != expected[line]:
            raise AssertionError((setup,words,buffer))
        return
    if words == ["npm","conf"] and display != (b"config\n" if setup=="fish" else b"config\0"):
        raise AssertionError((setup,words,display))
    if words == ["npm","run","none"] and display:
        raise AssertionError((setup,words,display))


def compare(npm, binary, setup, shell, words):
    results = []
    with tempfile.TemporaryDirectory(prefix="shell-pair-", dir=npm.parent) as td:
        root = Path(td)/"fixture"
        for exe in programs(npm, binary):
            cwd, env = environment(root, setup, words, exe, Path(td)/"entry")
            dump = invoke([*exe,"completion"],cwd,env)
            if dump[0] or dump[2] or not dump[1]:
                raise AssertionError((setup, words, dump))
            Path(env["ASSET"]).write_bytes(dump[1])
            if setup.startswith("bash"):
                cmd = [shell, "--noprofile", "--norc", "-c", BASH, "test", *words]
            elif setup == "fish":
                cmd = [shell, "-N", "-c", FISH]
            elif setup.startswith("zsh-"):
                env.update(STYLE=setup.split("-")[1],REAL_ZSH=shell)
                (root/"home/.zshrc").write_text(ZSH_RC)
                cmd = [shell, "-dfc", ZSH_DRIVER]
            else:
                raise ValueError(setup)
            result = invoke(cmd,cwd,env)
            trace = Path(env["RECORD"])
            if result[0] or result[2] or not (trace/"status").exists() or (trace/"duplicate").exists():
                raise AssertionError((setup, words, result, list(trace.iterdir())))
            argv = (trace/"argv").read_bytes().split(b"\0")
            point = env["POINT"]
            if setup == "zsh-compctl":
                point = str(int((trace/"point").read_bytes()))
                minimum = len(env["LINE"].encode()) + 1
                if int(point) < minimum or (env["LINE"].isascii() and int(point) != minimum):
                    raise AssertionError((setup, words, point))
            elif setup == "zsh-compdef":
                point = "0"
            elif setup == "fish":
                point = str(len(env["LINE"]))
            expected = [str(len(words)-1), env["LINE"], point,
                        "true" if setup=="fish" else "unset", "completion", "--", *words, ""]
            if argv != [w.encode() for w in expected]:
                raise AssertionError((setup, words, argv, expected))
            if (trace/"status").read_bytes() != b"0\n" or (trace/"stderr").read_bytes():
                raise AssertionError((setup, words, (trace/"status").read_bytes(), (trace/"stderr").read_bytes()))
            check_display(setup, words, trace, result[1])
            results.append((dump, result, snapshot(root)))
            shutil.rmtree(root)
    if results[0] != results[1]:
        a,b = [r[-1] for r in results]
        raise AssertionError((setup,words,[r[1] for r in results],
                              [k for k in sorted(a.keys()|b.keys()) if a.get(k) != b.get(k)]))
    return result[1]


def check(npm, binary, setups):
    for setup in setups:
        shell = shutil.which(setup.split("-")[0])
        if not shell:
            raise SystemExit(f"missing {setup} shell for completion integration")
        with ThreadPoolExecutor(max_workers=worker_count()) as pool:
            rows = list(pool.map(lambda w: compare(npm,binary,setup,shell,w), cases()))
        print(f"Completion shell {setup}: {len(rows)} matched callback and CLI traces.")


if __name__ == "__main__":
    from package_release import isolate
    isolate()
    with tempfile.TemporaryDirectory(prefix="shell-test-") as td:
        npm = Path(td) / "npm"
        export_reference(npm)
        binary = npm / "bin/vnpm"
        shutil.copy2(BIN/"vnpm", binary)
        check(npm, binary, ["bash", "bash-helpers", "fish", "zsh-compctl", "zsh-compdef"])
