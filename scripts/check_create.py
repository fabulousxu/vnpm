"""Observe libnpmexec requests without entering a registry or running a package."""

import json

from check_cli import Case
from check_data import check_values


def check_create(npm, env, binary):
    # test/lib/commands/init.js 'npm init <arg> -- other-args', scope, Git and explicit init-private.
    requests = ["react-app", "foo@", "foo@next", "foo@^1", "bar@npm:other", "@org", "@org@next",
                "@org@1.0.0", "@org@", "@org/sub", "@org/sub@1.2.3", "@org/create-foo", "@",
                "@scope@foo@bar", "org/pkg", "org/pkg#dev", "github:user/project.git#v1.2.3",
                "https://github.com/org/pkg.git", "git@github.com:org/pkg.git#main",
                "gitlab:group/repo", "gitlab:x/y/z", "bitbucket:a/b", "gist:abc", "gist:user/abc",
                "https://gist.github.com/user/abc", "sourcehut:~name/repo", "a/b#a/b",
                "1.2.3", "^1", "bad name@1", "bad@invalid%tag", "workspace:*", "./local",
                "name.tgz", "https://example.test/name.tgz", "git://host.test/p.git"]
    inputs = [json.dumps([flag, request, *tail]) for request in requests for flag in [None, True, False]
              for tail in [[], ["new-dir", "--some-option", "value with spaces", "--", ""]]]
    check_values(npm, env, binary, "create", inputs, """
      const path = require.resolve('libnpmexec')
      let call
      require.cache[path] = { id: path, filename: path, loaded: true, exports: async opts => {
        if (call) throw new Error('more than one exec request')
        call = [opts.args, Object.hasOwn(opts, 'initPrivate') ? opts.initPrivate : null]
      } }
      const Init = require('./lib/commands/init.js')
      async function run () {
        const results = []
        for (const text of inputs) {
          const [flag, ...args] = JSON.parse(text)
          const config = { validate () {}, get () {}, isDefault: k => k === 'init-private' && flag == null }
          const options = Object.freeze({ initPrivate: flag ?? false })
          const cmd = new Init({ config, flatOptions: options })
          call = null
          try { await cmd.exec(args) }
          catch (e) { results.push(['error', e.code || '', e.message]); continue }
          if (!call) throw new Error('missing exec request')
          results.push(call)
        }
        console.log(JSON.stringify(results))
      }
      run()
    """)


def unsupported_initializers():
    return [Case(["init", arg, *opts]) for opts in [[], ["--json"], ["--silent"]]
            for arg in ["./pkg", "file:../pkg", "local.tgz", "https://example.test/p.tar.gz",
                        "git://example.test/pkg.git", "bad name@1", "workspace:*", "^1.0", "@",
                        "name@bad+tag", "npm:foo", "a@npm:./local"]]
