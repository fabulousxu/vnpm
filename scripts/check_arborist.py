"""Arborist bin/options and bin/index in an exported, unchanged workspace."""

import json
import random

from check_data import check_values
from reference import BIN


OPTIONS = """
const NativeDate = Date
global.Date = class Date extends NativeDate {
  constructor(...args) { super(...(args.length ? args : [1704067200123])) }
  static now() { return 1704067200123 }
}
const opts = require.resolve('./workspaces/arborist/bin/lib/options.js')
console.log(JSON.stringify(inputs.map(entry => {
  const [cwd, home, args] = JSON.parse(entry)
  if (process.cwd() !== cwd || process.env.HOME !== home) throw Error('wrong paths')
  process.argv = ['node','arb',...args]
  delete require.cache[opts]
  return JSON.stringify(require(opts))
})))
"""


def words():
    base = ["actual", "~/work", "a", "b"]
    for command in ["actual","virtual","ideal","prune","reify","audit","license","funding","version","help"]:
        for path in [".", "../project", "~/x/../y", "/", "/tmp/name with spaces", ""]:
            yield [command, path, "tail"]
            yield ["--command",command,path,"query"]
            yield [command,"--path",path,"query"]
            yield ["--path="+path,"--command="+command,"a","b"]
    for opt in ["--add","--rm","--omit","--update","--workspaces","--global","--force","--global-style",
                "--prefer-dedupe","--legacy-peer-deps","--update-all","--before","--path","--cache",
                "--command","--loglevel","--colors","--timing","--logfile","--verbose","--dry-run",
                "--saveHidden","--save","--fix","--offline","--package-lock-only","--registry",
                "--include-workspace-root","--no-add","--no-rm","--no-path","--no-global",
                "--no-timing","--no-command","--no-colors","--no-loglevel","--no-workspaces",
                "--no-update-all","--no-before"]:
        for value in ["true","false","always","null","", "-1","a b","~/s","x=y","0","2024-06-30"]:
            yield [*base, opt+"="+value]
            yield [*base, opt, value]
        yield [*base,opt]
        yield [opt,*base,opt,"name"]
        yield [*base,opt,"--","--force"]
    for short in ["-q","--quiet","--logs","--log","-w","-g","-f","-gf","-fg","-fw","-qf",
                  "--color","--col","--c","-co","--ad","--pr","--global-s","--leg","--upd","--t",
                  "--update-a","--pa","--cache","--cache=~","--no-quiet","--no-color","--bad"]:
        yield [short, *base]
        yield [*base, short, "yes", "-f"]
        yield [short+"=abc",*base]
    # Array by itself has no String member. Even --no-omit in this
    # workspace leaves a value like "dev" for the positional query.
    for key in ("add", "rm", "omit", "update", "workspaces"):
        for prefix in ("--no-", "--no-no-"):
            flag = prefix + key
            for value in ("dev", "alias@1", "--force", "true", "false", "null", "", "a=b", "--"):
                yield [*base, flag + "=" + value, "tail"]
                yield [*base, flag, value, "tail"]
    for change in [[],["--update=p"],["--update", "a", "--update=b"],["--update=1","--update=1"]]:
        for all_flag in [[],["--update-all"],["--no-update-all"],["--update-all=false"]]:
            yield ["reify", *change, *all_flag]
            yield ["reify", *all_flag, *change]
    for a in [[], ["--"], ["--","--","-gf"], ["--no-force","--force"], ["--no-no-colors"],
              ["--loglevel=info","--logfile","--colors"], ["--command","--path","./p"],
              ["--add=a","--add=b","-w=abc","--workspaces","x"], ["--foo=a","--foo=b","--foo=c"],
              ["--timing=always","--path=~/p","--update-all=true","--before=2004-01-02T04:00:00Z"]]:
        yield a
        yield ["funding", ".", "alpha",*a]
    # workspaces/arborist/bin/lib/options.js also parses --before as a Date.
    from check_options import legacy_dates
    for value in legacy_dates():
        yield [*base, "--before=" + value]
        yield [*base, "--before", value]
    rng = random.Random(11367)
    stock = ["actual","a","./dir","license","--add","-q","--quiet","--add=b","--update","--update-all",
             "--no-update-all","--rm","--global","-fg","-w","--prefer-dedupe","--before=2021-05-04",
             "--before=invalid","--before","--workspaces","--workspaces=foo","--logs","--logfile=/tmp/x",
             "--timing=always","--no-colors","--loglevel","--loglevel=verbose","--command","--command=help",
             "--cache","--path","--dry-run","--save","--save-hidden=false","--no-save","--color",
             "--force","--","--no-force","--","--include","--no-omit","--no-omit=1","--force=false",
             "--update=foo","--omit=dev","--foo=1","--foo=false","1","true","false","null","x=y","-2",""]
    for _ in range(3072):
        yield rng.choices(stock, k=rng.randint(1,18))


def inputs(npm, env):
    return [json.dumps([str(npm),env["HOME"],args]) for args in words()]


SWITCHES = """
const Arborist = require('./workspaces/arborist')
const options = require.resolve('./workspaces/arborist/bin/lib/options.js')
console.log(JSON.stringify(inputs.map(entry => {
  process.argv = ['node', 'arb', ...JSON.parse(entry)]
  delete require.cache[options]
  const opts = new Arborist(require(options).arb).options
  return ['dryRun','packageLockOnly','ignoreScripts','offline','binLinks','formatPackageLock',
          'rebuildBundle','installLinks','preferOffline','preferOnline','foregroundScripts','ignoreExtension',
          'workspacesEnabled'].map(k => !!opts[k])
})))
"""


def switches():
    keys = ['dry-run','package-lock-only','ignore-scripts','offline','bin-links','format-package-lock',
            'rebuild-bundle','install-links','prefer-offline','prefer-online','foreground-scripts',
            'ignore-extension','workspaces-enabled']
    for flag in keys:
        for value in ('','0','1','true','false','null','no','arbitrary'):
            for form in [flag,flag.split('-')[0]+''.join(x.title() for x in flag.split('-')[1:])]:
                for prior in ([],['--no-'+form],['--'+form]):
                    yield json.dumps(['reify',*prior,'--'+form+'='+value])
    for setting in ('', '0', 'true', 'false', 'null', 'yes'):
        yield json.dumps(['prune', *['--'+key+'='+setting for key in keys]])


def check_options(npm, env):
    check_values(npm, {**env,"TZ":"UTC"}, BIN/"dataProbe", "arboristOptions",
                 inputs(npm,env), OPTIONS, deny_tcp=True)
    check_values(npm, env, BIN/"dataProbe", "arboristSwitches", list(switches()), SWITCHES, deny_tcp=True)
