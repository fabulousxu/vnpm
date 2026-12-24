"""@npmcli/config loadEnv and #loadObject name, list and warning semantics."""

import json

from check_cli import Case


def env_lists():
    keys = ("ca", "cidr", "orgs", "packages", "scopes")
    for key in keys:
        name = "npm_config_" + key
        for value in ("null", "false", "  null ", "null\n\nright", "left\n\nnull",
                      "left\n\nnull\n\nright", "null\n\nnull", "\n\n", "", "undefined"):
            for args in (["get", key], ["get", key, "tag"], ["config", "get", key], ["config", "list", "--json"]):
                for form in ("", f"{key}[]=base\n"):
                    yield key, Case(args, env={name: value}, files={"home/.npmrc": form})
        for form in (f"{key}=null\n", f"{key}[]=null\n", f"{key}[]=left\n{key}[]=null\n",
                     f"{key}[]=null\n{key}[]=right\n", f"{key}=false\n", f"{key}[]=false\n"):
            for args in (["get", key], ["config", "get", key], ["config", "list", "--json"], ["get", key, "tag"]):
                yield key, Case(args, files={"home/.npmrc": form})


MULTIPLE = ("allow-scripts", "ca", "cidr", "diff", "include", "min-release-age-exclude",
            "noproxy", "omit", "orgs", "package", "packages", "scopes", "workspace")


def list_shapes():
    for key in MULTIPLE:
        name = "npm_config_" + key.replace("-", "_")
        for value in (" \n\n x \n\n ", " \n\n ", " first \n\n \n\n last ", "one\n\ntwo\n\nnull",
                      "\n\nabc", "null\n\n", "false\n\n", "dev\n\noptional\n\n", " \n\nprod\n\ndev"):
            for args in (["get", key], ["config", "get", key], ["config", "list", "--json"], ["prefix"]):
                yield key, Case(args, env={name: value})


def env_aliases():
    for key in ("ca", "scope", "fetch-retries", "prefer-online", "package", "include", "tag",
                "https-proxy", "init.author.name", "allow-scripts", "min-release-age-exclude"):
        name = "npm_config_" + key.replace("-", "_")
        for values in (("one", "two"), ("true", "false"), ("left\n\nright", ""), ("", "null"),
                       ("dev", "optional"), ("1", "2"), ("null", "\n\ny\n\n")):
            env = {name: values[0], "npm_config_description": "false", name.upper(): values[1]}
            for args in (["get", key], ["config", "list", "--json"], ["get", key, "description"]):
                yield key, Case(args, env=env)


def expanded_env():
    for key in ("tag", "ca", "init.author.name", "package", "fetch-retries", "save-prefix"):
        name = "npm_config_" + key.replace("-", "_")
        for first, second in ((name, "npm_config_${opt}"), ("npm_config_${opt}", name),
                              ("npm_config_${opt}", "npm_config_${other}")):
            for args in (["config", "list", "--json"], ["get", key], ["config", "get", key, "description"]):
                env = {"opt": key, "other": key, first: "1", "npm_config_description": "false", second: "2"}
                yield key, Case(args, env=env)
    for value in ("1", "2", "optional", "\n\n", "hello\n\nworld"):
        for args in (["get", "ca", "tag"], ["config", "list", "--json"], ["prefix"]):
            yield "ca", Case(args, env={"opt": "ca", "npm_config_ca": "outer", "npm_config_tag": "middle",
                "npm_config_${opt}": value, "NPM_CONFIG_CA": "last"})


def file_expansion():
    for name in ("tag", "ca", "description", "fetch-retries", "custom", "optional", "strict-npmrc"):
        for args in (["get", name], ["prefix"], ["prefix", "--strict-npmrc"], ["config", "list", "--json"]):
            for src in ("project/.npmrc", "home/.npmrc", "prefix/npmrc"):
                for form in ("${NAME}=first\n", "tag=base\n${NAME}=sample\n", "${NAME}=1\n${OTHER}=2\n"):
                    yield name, Case(args, files={src: form}, env={"NAME": name, "OTHER": name})


def input_cases():
    yield from env_lists()
    yield from list_shapes()
    yield from env_aliases()
    yield from expanded_env()
    yield from file_expansion()


def source_cases(configs, source):
    if source not in {"cli", "env"}:
        raise ValueError(source)
    for key, sample in configs:
        values = dict.fromkeys((sample, "vnpm-test-value", "true", "false", "null", "undefined", "left\n\nright",
                                "", "  ", "0", "1", " , ", "a,b", "x=y"))
        for value in values:
            for args in (["config", "list", "--json"], ["get", key]):
                if source == "env":
                    case = Case(args, env={"npm_config_" + key.replace("-", "_"): value})
                else:
                    case = Case([*args, "--" + key + "=" + value])
                yield key, case


def ca_paths():
    """The optional path is flattened before the logger and the command."""
    for source in ("cli", "env", "project/.npmrc", "home/.npmrc", "prefix/npmrc"):
        for value in (".", "./missing", "./dir", "./file/child", "./empty", "./file", "./link", "./loop", "./missing-link", "x" * 256):
            for command in ("config list --json", "get cafile", "prefix", "--version --json", "config set tag=next"):
                files = {"project/file": "local fixture\n", "project/empty": b""}
                links = {"project/link": "dir", "project/loop": "loop", "project/missing-link": "missing"}
                args, env = command.split(), {}
                if source == "cli":
                    args.append("--cafile=" + value)
                elif source == "env":
                    env["npm_config_cafile"] = value
                else:
                    files[source] = "cafile=" + value + "\n"
                yield "cafile", Case(args, env=env, files=files, links=links, dirs=("project/dir",))


def ca_order():
    for document in (
        "cafile=.\ncache=true\n", "cache=true\ncafile=.\n",
        "cafile=.\n[editor]\nx=y\n", "cafile=.\nloglevel=invalid\n",
        "cafile=.\nuser-agent=true\n", "user-agent=true\ncafile=.\n",
        "cafile=.\ncafile=./file\n", "cafile=./file\ncafile=.\n",
        "cafile=${PLACE}/dir\n", "cafile=${PLACE}/file/child\n",
        "cafile=./loop\n", "cafile=./file\n", "cafile=./missing\n",
    ):
        for overrides in ((), ("--cafile=./file",), ("--cafile=./loop",)):
            for command in ("config list --json", "prefix", "config set tag=next", "--version --json"):
                yield "cafile", Case([*command.split(), *overrides],
                                     files={"project/file": "local fixture\n", "home/.npmrc": document},
                                     env={"PLACE": "{BASE}/project"},
                                     links={"project/loop": "loop"}, dirs=("project/dir",))


def prefix_cases():
    """workspaces/config/test/index.js, catch project config prefix error."""
    forms = (
        "prefix", "prefix=", "prefix=  ", "prefix=false", "prefix=null", "prefix=true",
        "prefix=undefined", "prefix=0", 'prefix="false"', "prefix='null'", "prefix=[]",
        "prefix=./sub", "prefix=~", "prefix[]=false", "prefix[]=null", "[prefix]\nx=y",
        "prefix=./sub\nprefix=false", "prefix=false\nprefix=./sub", "${KEY}=./sub",
        "${KEY}=false", "prefix=${SUB}", "prefix=${EMPTY}", "prefix=${MISSING}",
        "${KEY}=./sub\nprefix=", "prefix=\n${KEY}=./sub",
    )
    for form in forms:
        for before, after, env, args in (
            ("", "", {}, []),
            ("production=true\n", "", {}, []),
            ("", "only=dev\n", {}, ["--color=always"]),
            ("", "", {"npm_config_production": "true"}, ["--also=dev"]),
            ("", "", {}, ["--loglevel=silent"]),
        ):
            base = {"KEY": "prefix", "SUB": "sub-config", "EMPTY": ""}
            files = {"project/.npmrc": before + form + "\n", "home/.npmrc": after}
            for cmd in ("prefix", "config list --json", "get prefix", "--version"):
                yield "prefix", Case([*cmd.split(), *args], files=files, env={**base, **env})


def prefix_sequence():
    for child in (False, True):
        for value in ("prefix=./sub", "prefix=false", "${KEY}=./sub"):
            for cmd in ("prefix", "get prefix", "--version", "config list --json"):
                for flags in ([], ["--production"], ["--also=dev", "--loglevel=bogus"],
                              ["--also=dev", "--color=always"], ["--loglevel=error"], ["-g"]):
                    root = {"name": "root", "version": "1.0.0", "workspaces": ["child"]}
                    files = {
                        "project/package.json": json.dumps(root),
                        "project/child/package.json": '{"name":"child","version":"1.0.0"}',
                        "project/child/.npmrc": "also=dev\nprefix=./subpackage\n",
                        "project/.npmrc": "only=dev\n" + value + "\nproduction=true\n",
                        "home/.npmrc": "also=dev\n", "prefix/npmrc": "dev=true\n",
                    }
                    yield "prefix", Case([*cmd.split(), *flags], files=files,
                                         env={"KEY": "prefix", "npm_config_optional": "true"},
                                         cwd="project/child" if child else "project")


def interpolation_cases():
    """@npmcli/config #loadObject, env-replace, parse-field and loadEnv."""
    env = {"key": "tag", "suffix": "g", "value": " ${inner} ", "inner": "next",
           "num": " 25 ", "list": "one\n\ntwo", "falsehood": "false", "empty": ""}
    # Aliases may be separated by other names. A missing optional
    # reference still participates in the name and the value.
    texts = (
        "${key}=${value}\n", "${absent?}ta${suffix}=a${absent?}b\n",
        "ta${suffix}=first\nmessage=mid\ntag=${value}\n",
        "tag=${value}\nmessage=mid\n${key}=${empty}\n",
        "tag=${empty?}x${absent}\n",
        "${key}=${broken${value}${inner}\n",
        "fetch-retries=${num}\ncolor=${falsehood}\n",
        "ca[]=${list}\nca[]=${value}\n", "ca=${list}\n",
        "save-prefix='${value}'\nmessage=${empty?}\n",
        "${key}=a${inner}b\n${key}=${value}\n",
        "message=${absent?}${inner}${empty?}${value}\n",
        *("message=" + "\\" * count + "${value}\n" for count in range(1, 7)),
    )
    commands = (["get", "tag", "message", "save-prefix", "ca", "fetch-retries", "color"],
                ["config", "list", "--json"], ["config", "list", "--strict-npmrc"])
    for args in commands:
        for source in ("project/.npmrc", "home/.npmrc", "prefix/npmrc"):
            for text in texts:
                yield Case(args, files={source: text}, env=env)
        for assignments in (
            {"npm_config_${key}": "${value}", "npm_config_tag": "${inner}"},
            {"npm_config_tag": "${inner}", "npm_config_ta${suffix}": "${value}"},
            {"npm_config_${key}": "${inner}", "NPM_CONFIG_${KEY}": "${value}"},
            {"npm_config_ca": " ${list}\n\n${inner} "},
            {"npm_config_fetch_retries": "${num}", "npm_config_color": "${falsehood}"},
            {"npm_config_save_prefix": "${absent?}", "npm_config_message": "${empty}"},
            *({"npm_config_message": "\\" * count + "${value}"} for count in range(7)),
        ):
            yield Case(args, env={**env, **assignments})
