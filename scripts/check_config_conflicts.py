"""@npmcli/config exclusive options conflict, source order and name expansion."""

from check_cli import Case


def conflict_inputs():
    for (left, x), (right, y) in (
        (("save-dev", "true"), ("save-optional", "true")),
        (("save-prod", "false"), ("save-peer", "false")),
        (("expect-result-count", "0"), ("expect-results", "false")),
        (("provenance", "false"), ("provenance-file", "./file")),
    ):
        for aa, bb in ((left, right), (left, "${two}"), ("${one}", right), ("${one}", "${two}")):
            first = aa + "=" + x + "\n"
            second = bb + "=" + y + "\n"
            ea = "npm_config_" + aa.replace("-", "_")
            eb = "npm_config_" + bb.replace("-", "_")
            for options, variables, files in (
                ([], {}, {"project/.npmrc": first + second}),
                ([], {}, {"project/.npmrc": second + first}),
                ([], {}, {"home/.npmrc": first, "prefix/npmrc": second}),
                ([], {}, {"home/.npmrc": first, "project/.npmrc": second}),
                ([], {ea: x}, {"home/.npmrc": second}),
                ([], {eb: y}, {"home/.npmrc": first}),
                ([], {ea: x, eb: y}, {}),
                ([], {eb: y, ea: x}, {}),
                (["--" + left + "=" + x], {eb: y}, {}),
                (["--" + right + "=" + y], {}, {"home/.npmrc": first}),
                (["--" + left + "=" + x], {eb: y}, {"project/.npmrc": second}),
                (["--" + right + "=" + y], {ea: x}, {"project/.npmrc": first}),
            ):
                for cmd in ("--version", "config list --json", "get " + left, "prefix"):
                    yield left, Case([*cmd.split(), *options], files=files,
                                     env={"one": left, "two": right, **variables})


def conflict_order():
    # The first conflicting sibling in the definition determines skip vs error.
    for cli, first, last in (
        ("save-peer", "save-dev", "save-prod"), ("save-dev", "save-peer", "save-prod"),
        ("save-prod", "save-optional", "save-peer"), ("save-optional", "save-prod", "save-peer"),
    ):
        named = "npm_config_" + last.replace("-", "_")
        alias = "npm_config_${key}"
        for flags, environment, files in (
            ([], {alias: "true", named: "true"}, {}),
            ([], {named: "true", alias: "true"}, {}),
            ([], {named: "true", "npm_config_${other}": "false"}, {}),
            ([], {"npm_config_${other}": "true", named: "false"}, {}),
            ([], {alias: "true"}, {"project/.npmrc": last + "=true\n"}),
            ([], {}, {"project/.npmrc": "${key}=false\n" + last + "=true\n"}),
            ([], {}, {"project/.npmrc": last + "=true\n${key}=false\n"}),
            ([], {}, {"project/.npmrc": last + "=true\n${key}=false\n" + first + "=false\n"}),
            (["--" + last], {}, {"project/.npmrc": "userconfig=./settings\n", "project/settings": "globalconfig=./.npmrc\n"}),
            (["--" + last], {}, {"home/.npmrc": "[globalconfig]\na=b\n"}),
            ([], {}, {"project/.npmrc": last + "=true\nuserconfig=./settings\n",
                      "project/settings": "globalconfig=./.npmrc\n"}),
            ([], {"npm_config_${other}": "false"}, {"project/.npmrc": "${key}=true\n"}),
        ):
            for command in ("config list --json", "--version", "get " + first, "prefix", "config set tag=check"):
                options = [*command.split(), "--" + cli, *flags]
                yield cli, Case(options, files=files, env={"key": first, "other": last, **environment})
