"""@npmcli/config loadCLI, #loadObject and the two inherited path setters."""

from check_cli import Case
from check_config_roundtrip import check_option_group, entries
from check_data import json_equal
from check_options import results
from reference import BIN


def name_inputs(configs, environment):
    for index, (name, sample) in enumerate(configs):
        key = f"OPTION_{index}"
        environment[key] = name
        alias = "--${" + key + "}"
        literal = "--" + name
        for value in dict.fromkeys((sample, "test-value", "true", "false", "null", "undefined", "0", "",
                                    "first\n\nsecond", "  abc  ", "${FIELD}", "${UNKNOWN?}")):
            yield [alias + "=" + value]
        yield [alias]
        yield [alias, "arg"]
        yield [alias + "=x", alias + "=y"]
        yield [alias + "=null", alias + "=false"]
        yield [alias + "=${FIELD}", alias + "=${OTHER}"]
        yield [alias + "=test-value", literal + "=" + sample]
        yield [literal + "=" + sample, alias + "=test-value"]
        yield [literal + "=" + sample, alias + "=true", literal + "=false"]
        yield ["--other=1", alias + "=true", "--another=2", alias + "=value"]
    for name, short in (("globalconfig", "GC"), ("global-ignore-file", "GI")):
        environment[short] = name
        environment[short + "_SECOND"] = name
        first = "--${" + short + "}"
        second = "--${" + short + "_SECOND}"
        literal = "--" + name
        for keys in ((first, second, literal), (second, literal, first), (literal, first, second)):
            for value in ("null", "true", "undefined", "first", "${FIELD}"):
                a, b, c = keys
                yield [a + "=" + value, "--tag=one", b + "=second", "--scope=three", c + "=third"]
                yield ["--tag=x", b + "=second", "--scope=four", a + "=" + value, c + "=last"]
                yield [a + "=" + value, a + "=duplicate", "--tag=middle", b + "=y", "--other=z"]


def named_cli():
    for name, value in (("tag", "next"), ("prefix", "./local"), ("save-dev", "true"),
                        ("save-dev", "false"), ("only", "dev"), ("loglevel", "silent"),
                        ("location", "project"), ("scope", "foo"), ("workspace", "child"),
                        ("color", "always"), ("before", "2021-01-01"), ("registry", "https://example.invalid")):
        for flags in (["--${KEY}=" + value], ["--${KEY}", value],
                      ["--${KEY}=" + value, "--" + name + "=true"],
                      ["--" + name + "=false", "--${KEY}=" + value],
                      ["--${KEY}=" + value, "--${OTHER}=false"],
                      ["--${KEY}=" + value, "--save-peer"]):
            for command in ("config list --json", "--version", "get " + name, "prefix"):
                yield name, Case([*command.split(), *flags], env={"KEY": name, "OTHER": name})


def more_names():
    for name in ("ca", "workspace", "tag", "save-dev", "user-agent", "before", "only", "loglevel",
                 "registry", "location", "include", "omit", "cache", "searchexclude", "color", "prefix"):
        for flags in (
            ["--${KEY}=null"], ["--${KEY}=false"], ["--${KEY}=undefined"], ["--${KEY}="],
            ["--${KEY}=a\n\nb"], ["--${KEY}=${DATA}"],
            ["--${KEY}=true", "--${KEY}=false"], ["--${KEY}=one", "--${KEY}=two"],
            ["--${KEY}=${DATA}", "--${KEY}=${OTHER}"],
        ):
            for command in ("config list --json", "config list --long", "prefix", "--version", "get " + name):
                yield name, Case([*command.split(), *flags], env={"KEY": name, "DATA": "${OTHER}", "OTHER": "two"})


def path_writes():
    for name in ("globalconfig", "global-ignore-file"):
        key = "npm_config_" + name.replace("-", "_")
        for source in ("cli", "env", "project/.npmrc", "home/.npmrc"):
            for keys in (("${first}", name), (name, "${first}"), ("${first}", "${second}", name),
                         ("${first}", name, "${second}"), (name, "${second}", "${first}")):
                for first in ("../first", "null", "false"):
                    rows = [(keys[0], first), ("scope", "scope"), (keys[1], "../second")]
                    if len(keys) == 3:
                        rows.extend([("tag", "middle"), (keys[2], "../last")])
                    files = {"first": "fund=false\n", "second": "fund=true\n", "last": "fund=false\n"}
                    env = {"first": name, "second": name, key: None}
                    args = []
                    if source == "cli":
                        args = [f"--{k}={v}" for k, v in rows]
                    elif source == "env":
                        # Remove the fixture's default key so reinsertion preserves declared order.
                        for k, v in rows:
                            env["NPM_CONFIG_" + k.replace("-", "_")] = v
                    else:
                        files[source] = "".join(f"{k}={v}\n" for k,v in rows)
                    for command in ("config list --json", "config list --long", "get " + name, "get fund"):
                        yield name, Case([*command.split(), *args], files=files, env=env)


def check_config_names(npm, env, binary):
    configs = entries(npm, env)
    environment = dict(env, FIELD="nested-${OTHER}", OTHER="literal")
    inputs = list(name_inputs(configs, environment))
    if len(inputs) != 4020:
        raise AssertionError(("expanded name coverage", len(inputs)))
    for case, expected, actual in results(npm, environment, BIN / "argvProbe", inputs):
        if not json_equal(expected, actual):
            raise AssertionError(("expanded name", case, expected, actual))
    print("Expanded CLI names: 4,020 complete configuration records across 191 definitions match.")
    check_option_group(npm, binary, "Named CLI options", list(named_cli()), {0: 128, 1: 160})
    check_option_group(npm, binary, "Named CLI option shapes", list(more_names()), {0: 329, 1: 391})
    check_option_group(npm, binary, "Inherited path assignments", list(path_writes()), {0: 420, 1: 60})
