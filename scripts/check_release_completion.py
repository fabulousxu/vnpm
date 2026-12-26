"""Exercise the public completion protocol for registry commands offline."""

from concurrent.futures import ThreadPoolExecutor

from check_cli import worker_count
from check_completion import candidate
from mock_registry import compare_results
from offline_pair import pair


def cases():
    # test/lib/commands/{stage/index,access,org,owner,team,profile,token,audit,dist-tag}.js
    # Candidate order here is the CLI's order. Some JS tests use partial matches.
    modes = ("auth-and-writes", "auth-only")
    lists = ("packages", "collaborators")
    choices = {
        "stage": ("publish", "list", "view", "approve", "reject", "download"),
        "access": ("get", "grant", "list", "revoke", "set"),
        "access list": lists,
        "access ls": lists,
        "access get": ("status",),
        "access set": ("status=public", "status=private", "mfa=none", "mfa=publish",
                       "mfa=automation", "2fa=none", "2fa=publish", "2fa=automation"),
        "access grant": ("read-only", "read-write"),
        "org": ("set", "rm", "ls"),
        "owner": ("add", "rm", "ls"),
        "team": ("create", "destroy", "add", "rm", "ls"),
        "profile": ("enable-2fa", "disable-2fa", "get", "set"),
        "profile enable-2fa": modes,
        "profile enable-tfa": modes,
        "token": ("list", "revoke", "create"),
        "audit": ("fix", "signatures"),
        "dist-tag": ("add", "rm", "ls"),
    }
    for words, values in choices.items():
        yield candidate(["npm", *words.split(), ""]), values
    # Unknown subcommands can reject inside JS. The CLI reports no candidates.
    empty = {
        "stage": ("publish",),
        "access": ("grant read-only", "grant read-write", "revoke", "foobar"),
        "org": ("ls", "add", "rm", "set", "flurb"),
        "owner": ("add", "ls", "rm foo"),
        "team": (*choices["team"], "missing-subcommand"),
        "profile": ("disable-2fa", "disable-tfa", "get", "set", "asdf"),
        "token": (*choices["token"], "foobar"),
        "audit": (*choices["audit"], "repare"),
        "dist-tag": ("foobar",),
    }
    for command, suffixes in empty.items():
        for suffix in suffixes:
            yield candidate(["npm", command, *suffix.split(), ""]), ()
    # profile's provider treats an explicit empty subcommand as absent.
    for tail in ([], ["field"]):
        yield candidate(["npm", "profile", "", *tail, ""]), choices["profile"]
    # Preserve an empty permission argument before the current word.
    yield candidate(["npm", "access", "grant", "", ""]), ()


def check_release_completion(npm, binary, isolated_env):
    def check(item):
        i, (case, expected) = item
        a, b = pair(npm, binary, isolated_env, case, i)
        compare_results(f"release completion {i} {case.args!r}", a, b)
        if b[:3] != (0, "".join(word + "\n" for word in expected).encode(), b""):
            raise AssertionError((case.args, expected, b[:3]))

    rows = list(cases())
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(check, enumerate(rows)))
    print(f"Release completion: {len(rows)} offline candidate lists and empty results match.")
