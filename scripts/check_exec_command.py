"""Observe libnpmexec's executable selection and command construction
without launching any of the generated shell commands."""

from itertools import product
import json
from check_data import check_values


def command_data():
    for name, bins in product(["p", "scope", "x", "a", "@o/p", "@foo/foo", "@s/a", "missing"],
         [None,{},{"p":"run"}, {"a":"b", "p":"c"}, {"p":"x", "a":"x"},
          {"b":"f", "a":"f", "p":"f"}, {"a":"x", "p":"x", "b":"z"}, {"foo":"bin","a":"b"},
          {"1":"x","2":"y","x":"a"},{"p":"","a":"1"},{"scope":"ok","p":None}]):
        yield {"manifest":{"name":name,"bin":bins}}
    tools = ["","node", "my tool", "a'b", "'x'", "a='x'", "\n", "\t", "a\u0001b", "🐱", "--not-an-option",
             "a|b","a & b","$VAR","$(echo x)", "`echo x`", "echo; x", "a>b","abc\\def","~","a*?[0]",
             'tool"two"', "%PATH%","foo!", "a^b", "P@ck@ge", "‘hi’", "a‚‛b", "x = (echo y)"]
    for shell, tool, tail in product(["sh","/bin/bash","/usr/bin/zsh","cmd","cmd.exe","C:\\path\\CMD.EXE",
                        "/path/cmd", "pwsh", "/bin/PoWeRSheLL.EXE", "C:\\path\\PWSH", "custom-cmd"],
                        tools, [[],["","--","a b","'", "x;echo test","‘hi’"]]):
        yield {"shell":shell,"args":[tool,*tail]}
    for shell, call in product(["sh","bash","cmd.exe","pwsh"],["","echo $npm_command","a; b","'quoted'"]):
        yield {"shell":shell,"call":call,"args":[]}


def check_exec_command(npm,env,binary):
    inputs = [json.dumps(x, ensure_ascii=False) for x in command_data()]
    check_values(npm,env,binary,"execCommand",inputs,r"""
      const script = require.resolve('@npmcli/run-script')
      const runFile = require.resolve('./workspaces/libnpmexec/lib/run-script.js')
      const fromExec = require('node:module').createRequire(runFile).resolve('@npmcli/run-script')
      if (script !== fromExec) throw new Error('unexpected run-script resolution')
      require.cache[script] = { id:script, filename:script, loaded:true, exports: opts => {
        if (opts.event !== 'npx' || opts.stdio !== 'inherit') throw new Error('unexpected event')
        return [opts.pkg.scripts.npx, opts.args]
      } }
      const run = require(runFile)
      const getBin = require('./workspaces/libnpmexec/lib/get-bin-from-manifest.js')
      async function check () {
        const rows = []
        for (const s of inputs) {
          const {manifest, shell, args, call=''} = JSON.parse(s)
          if (manifest) {
            try { rows.push(getBin(manifest)) }
            catch (e) {
              if (e.message !== 'could not determine executable to run') throw e
              rows.push(null)
            }
            continue
          }
          try {
            rows.push(await run({args,call,flatOptions:{},path:'.',runPath:'.',scriptShell:shell,binPaths:[]}))
          } catch (e) {
            if (e.code !== 'EINVALIDCOMMAND') throw e
            rows.push(['error',e.code,e.message])
          }
        }
        console.log(JSON.stringify(rows))
      }
      check()
    """)
