import Vnpm.Package.Init.Custom
import Vnpm.Runtime.Prompt
import Vnpm.Runtime.Stamp
import Vnpm.Data.Utf8

namespace Vnpm.Runtime.InitModule

open Package.Init.Custom

/-- Only the user-selected JavaScript template and its local imports run
    here. The program itself is fixed. The host keeps object identities
    and callbacks, while Lean chooses the next field, prompt and write. -/
private def adapter := r#"
const fs = require('node:fs')
const { compileFunction } = require('node:vm')
const { createRequire, Module } = require('node:module')
const path = require('node:path')
const { promisify } = require('node:util')
const [mark] = process.argv.splice(1)
let pending = Buffer.alloc(0)
function input () {
  let split
  while ((split = pending.indexOf(10)) < 0) {
    const buf = Buffer.allocUnsafe(16384)
    const n = fs.readSync(0, buf)
    if (!n) throw new Error('initializer input closed')
    pending = Buffer.concat([pending, buf.subarray(0, n)])
  }
  const line = pending.subarray(0, split)
  pending = pending.subarray(split + 1)
  return JSON.parse(line.toString())
}
function send (packet) {
  const buf = Buffer.from(mark + JSON.stringify(packet) + '\n')
  for (let n = 0; n < buf.length;) n += fs.writeSync(1, buf, n, buf.length - n)
}
const slots = []
const values = new Map()
function query (op, key, src, handle) {
  const name = String(key)
  send(['config', op, name, src == null ? null : String(src), handle, !!slots[handle]])
  const [kind, value, source] = input()
  if (kind === 'error') throw new Error(value)
  if (kind === 'slot') return slots[value]
  if (kind === 'number') return Number(value)
  if (!source) return value
  const id = source + ':' + name
  if (!values.has(id)) values.set(id, kind === 'date' ? new Date(value) : value)
  return values.get(id)
}
const config = {
  loaded: true,
  get: (k, s) => query('get', k, s),
  find: k => query('find', k),
  isDefault: k => query('isDefault', k),
  set: (k, v, s = 'cli') => query('set', k, s, slots.push(v) - 1),
  delete: (k, s = 'cli') => query('delete', k, s),
}
async function start (init) {
  const { file, body } = init
  const callbacks = []
  const prompts = new Map()
  const prefix = require('node:crypto').randomBytes(8).toString('hex')
  function prompt (...args) {
    const id = prefix + '-' + prompts.size
    prompts.set(id, args.map(arg => {
      if (typeof arg === 'string') return arg
      if (typeof arg === 'function') return [null, null, callbacks.push(arg) - 1]
      if (!arg || typeof arg !== 'object') return null
      const { prompt, default: value, transform } = arg
      return [prompt, value, transform ? callbacks.push(transform) - 1 : null]
    }))
    return id
  }
  const local = createRequire(file)
  const mod = new Module(file, module)
  mod.filename = file
  mod.paths = Module._nodeModulePaths(path.dirname(file))
  mod.loaded = true
  mod.require = local
  const ctx = {
    yes: init.yes, config, filename: init.filename, dirname: init.dirname,
    basename: init.basename, package: init.package, prompt,
    __filename: file, __dirname: path.dirname(file), __basename: path.basename(file),
    module: mod, require: local, exports: mod.exports,
  }
  const run = compileFunction(body, Object.keys(ctx), { filename: file })
  run.apply(ctx, Object.values(ctx))
  ctx.res = mod.exports
  const stack = [{ obj: ctx.res }]
  send(['keys', Object.keys(ctx.res)])
  let slot
  for (;;) {
    const [op, arg, index] = input()
    const parent = stack.at(-1).obj
    switch (op) {
      case 'read': {
        const value = parent[arg]
        slot = { obj: value, key: arg }
        if (prompts.has(value)) {
          const fallback = ctx[arg]
          send(['prompt', prompts.get(value), typeof fallback === 'object' ? null : fallback])
        } else if (typeof value === 'function') {
          send(['function', Boolean(value.length)])
        } else if (value !== null && typeof value === 'object') {
          stack.push(slot)
          send(['keys', Object.keys(value)])
        } else send(['value'])
        break
      }
      case 'leave': {
        const child = stack.pop()
        stack.at(-1).obj[child.key] = child.obj
        send(['ok'])
        break
      }
      case 'call': {
        const fn = arg ? promisify(slot.obj) : slot.obj
        parent[slot.key] = await fn.call(ctx)
        send(['ok'])
        break
      }
      case 'answer': {
        const fn = callbacks[index]
        try {
          const result = index === null ? arg : await fn(arg)
          if (result instanceof Error && result.notValid) throw result
          parent[slot.key] = result
          send(['ok'])
        } catch (e) {
          if (!e?.notValid) throw e
          send(['retry', String(e.message)])
        }
        break
      }
      case 'finish':
        return send(['result', init.package, Object.fromEntries(Object.entries(ctx.res)), !!config.get('silent')])
      default:
        throw new Error('unknown initializer operation')
    }
  }
}
async function serve () {
  Object.assign(config, input())
  for (;;) {
    const packet = input()
    if (packet === null) return
    try {
      if (Array.isArray(packet)) {
        const [file, ...flags] = packet
        send(['options', path.resolve(config.get(file)), ...flags.map(k => !!config.get(k))])
      } else {
        await start(packet)
      }
    } catch (e) {
      send(['error', typeof e?.code === 'string' ? e.code : '', String(e?.message ?? e)])
    }
  }
}
serve()
"#

inductive Failure where
  | eof
  | error (code message : String)
  deriving Repr

private abbrev Run := ExceptT Failure IO

structure Session where
  cfg : Config.Layers
  workspaceConfig : IO.Ref Config.Layers
  sources : IO.Ref Sources
  edits : IO.Ref Edits
  token : String
  input : IO.FS.Handle
  output : IO.FS.Handle

private def bad := Failure.error "" "Invalid init module response"

private def send (s : Session) (data : Json) : Run Unit := do
  s.input.putStrLn data.render
  s.input.flush

/-- Module stdout and return frames may occur on the same line. The
    framing token is private to this child and is not a trust boundary. -/
private def exchange (s : Session) (data : Json) : Run Json := do
  send s data
  for _ in [:1000000] do
    let line ← s.output.getLine
    if line.isEmpty then throw (.error "" "Unexpected end of init module output")
    match line.splitOn s.token with
    | [_] => Script.standard line
    | [before, raw] =>
      Script.standard before
      match Json.parse raw with
      | .ok (.arr [.str "config",.str method,.str key,src,handle,.bool flag]) =>
        let (next, reply) := query s.cfg (← s.edits.get) method key src handle.render.toNat?
        s.edits.set next
        s.workspaceConfig.modify (changeFlag · method key src flag)
        send s reply
      | .ok (.arr [.str "error",.str code,.str message]) => throw (.error code message)
      | .ok frame => return frame
      | .error _ => throw bad
    | _ => throw bad
  throw (.error "" "Excessive init module output")

private def keys (items : List Json) : Run (List String) := do
  let some names := items.mapM Json.string? | throw bad
  return names

private def expect (s : Session) (data : Json) : Run Unit := do
  let .arr [.str "ok"] ← exchange s data | throw bad

private def answer (s : Session) (key : String) (args : List Json) (fallback : Json) : Run Bool := do
  let q := question args
  let ask ← match q.render key fallback with
    | .ok ask => pure ask
    | .error why => throw (.error "" why)
  let some value ← Prompt.ask ask | throw .eof
  match ← exchange s (.arr [.str "answer",.str value,q.transform.getD .null]) with
  | .arr [.str "ok"] => return true
  | .arr [.str "retry",.str msg] => Script.standard (msg ++ "\n"); return false
  | _ => throw bad

structure Visit where
  mode : Mode
  file : String

def Session.prepare (s : Session) : IO (Except Failure Visit) := ExceptT.run do
  let keys := ["init-module", "yes", "force", "y", "f"]
  let .arr [.str "options",.str file,.bool yes,.bool force,.bool y,.bool f] ←
      exchange s (.arr (keys.map Json.str)) | throw bad
  return ⟨mode yes force y f, file⟩

private def source (s : Session) (file : String) : IO (Option String) := do
  let cache ← s.sources.get
  if let some body := cache.lookup file then return some body
  unless ← isFile file do return none
  let .ok bytes ← (IO.FS.readBinFile file).toBaseIO | return none
  let body := Utf8.decode bytes
  s.sources.set (remember cache file body)
  return some body

def Session.run (s : Session) (v : Visit) (dir : String) (pkg : Json) :
    IO (Except Failure (Option Output)) := ExceptT.run do
  let some body ← source s v.file | return none
  let path := System.FilePath.mk dir
  let input := Json.obj [("yes",.bool v.mode.automatic), ("file",.str v.file), ("body",.str body),
    ("dirname",.str dir), ("basename",.str (path.fileName.getD "")),
    ("filename",.str (path / "package.json").toString), ("package",pkg)]
  let mut stack ← match ← exchange s input with
    | .arr [.str "keys",.arr names] => pure [← keys names]
    | _ => throw bad
  for _ in [:1000000] do
    match next stack with
    | .read k rest =>
      match ← exchange s (.arr [.str "read",.str k]) with
      | .arr [.str "keys",.arr names] => stack := (← keys names) :: rest
      | .arr [.str "value"] => stack := rest
      | .arr [.str "function",.bool callback] =>
        expect s (.arr [.str "call",.bool callback])
      | .arr [.str "prompt",.arr args,fallback] =>
        if ← answer s k args fallback then stack := rest
      | _ => throw bad
    | .leave rest =>
      expect s (.arr [.str "leave"])
      stack := rest
    | .finish =>
      let .arr [.str "result",edited@(.obj _),exported@(.obj _),.bool quiet] ←
          exchange s (.arr [.str "finish"]) | throw bad
      return some ⟨edited,exported,quiet⟩
  throw (.error "" "Init module did not finish its fields")

/-- One child owns the config object and imported JS modules of one init
    command. Control returns to Lean between every pair of directories. -/
def withSession (node : String) (cfg : Config.Layers) (paths : Config.Paths)
    (action : Option Session → IO CLI.Result) : IO (Except Failure CLI.Result) := do
  unless ← isFile (cfg.string "init-module") do return .ok (← action none)
  if node == (← IO.appPath).toString then return .error (.error "" "Node executable not found")
  let token := "vnpm-" ++ (← uuid) ++ ":"
  let child ← IO.Process.spawn {
    cmd := node
    args := #["--no-global-search-paths","--input-type=commonjs","-e",adapter,token]
    env := #[("NODE_OPTIONS",none),("NODE_PATH",none),("NODE_DISABLE_COMPILE_CACHE",some "1")]
    stdin := .piped, stdout := .piped }
  try
    let s : Session := ⟨cfg,← IO.mkRef cfg,← IO.mkRef [],← IO.mkRef [],token,child.stdin,child.stdout⟩
    let init := Json.obj [("prefix",.str (paths.base cfg.isGlobal)),
      ("localPrefix",.str paths.localPrefix), ("globalPrefix",.str paths.globalPrefix)]
    let .ok () ← (send s init).run | return .error bad
    let result ← action (some s)
    if result.exitCode == 0 then
      let .ok () ← (send s .null).run | return .error bad
      Script.standard (← child.stdout.readToEnd)
      let code ← child.wait
      if code != 0 then return .error (.error "" s!"Init module exited with code {code}")
    return .ok result
  finally
    if (← child.tryWait).isNone then
      let _ ← child.kill.toBaseIO
      let _ ← child.wait

end Vnpm.Runtime.InitModule
