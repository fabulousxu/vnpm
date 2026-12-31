import Vnpm.Package.Init.Custom
import Vnpm.Runtime.Prompt
import Vnpm.Runtime.InitChannel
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
// The npm process exposes a graceful-fs read shim. In particular Node
// distinguishes two arguments from an explicit undefined length. Keep
// private control traffic independent of changes to fs by the template.
const { readSync, writeSync } = fs
fs.readSync = function (fd, buf, offset, length, position) {
  for (let retries = 10; ; --retries) {
    try {
      return readSync(fd, buf, offset, length, position)
    } catch (err) {
      if (err?.code !== 'EAGAIN' || !retries) throw err
    }
  }
}
function read (size) {
  const bytes = Buffer.allocUnsafe(size)
  for (let offset = 0; offset < size;) {
    const n = readSync(3, bytes, offset, size - offset, null)
    if (!n) throw new Error('initializer channel closed')
    offset += n
  }
  return bytes
}
function input () {
  return JSON.parse(read(read(4).readUInt32BE()).toString())
}
function send (packet) {
  const body = Buffer.from(JSON.stringify(packet))
  const header = Buffer.allocUnsafe(4)
  header.writeUInt32BE(body.length)
  for (const bytes of [header, body]) {
    for (let n = 0; n < bytes.length;) n += writeSync(3, bytes, n, bytes.length - n)
  }
}
// A write to a pipe may still be queued when the synchronous control
// reply is ready. Drain pending bytes before Lean prints a prompt or
// the generated manifest, including when the template did not await it.
async function visible (packet) {
  for (const stream of [process.stdout, process.stderr]) {
    if (stream.writableLength && !stream.writableEnded && !stream.destroyed) {
      await new Promise((resolve, reject) =>
        stream.write('', error => error ? reject(error) : resolve()))
    }
  }
  send(packet)
}
// At a command boundary a null frame asks for the template's exitCode.
// Wait for the CLI to write its result before running the exit listeners.
// An exit listener can still use config.get over the same channel.
function command () {
  const packet = input()
  if (packet !== null) return packet
  send(['status', process.exitCode ?? 0])
  process.exit(input())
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
    const [op, arg, index] = command()
    const parent = stack.at(-1).obj
    switch (op) {
      case 'read': {
        const value = parent[arg]
        slot = { obj: value, key: arg }
        if (prompts.has(value)) {
          const fallback = ctx[arg]
          await visible(['prompt', prompts.get(value), typeof fallback === 'object' ? null : fallback])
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
          await visible(['retry', String(e.message)])
        }
        break
      }
      case 'finish':
        return visible(['result', init.package, Object.fromEntries(Object.entries(ctx.res)), !!config.get('silent')])
      default:
        throw new Error('unknown initializer operation')
    }
  }
}
async function serve () {
  const { fields, argv } = input()
  Object.assign(config, fields)
  // Hide the adapter's eval source and input type from the template.
  process.execArgv.splice(1)
  process.argv = [process.execPath, ...argv]
  process.on('exit', code => {
    send(['exit', code])
    process.exitCode = input()
  })
  for (;;) {
    const packet = command()
    try {
      if (Array.isArray(packet)) {
        const [file, ...flags] = packet
        send(['options', path.resolve(config.get(file)), ...flags.map(k => !!config.get(k))])
      } else {
        await start(packet)
      }
    } catch (e) {
      await visible(['error', typeof e?.code === 'string' ? e.code : '', String(e?.message ?? e)])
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

inductive Phase where
  | running
  | interrupted
  | reported
  | closed (reported : Bool)

structure Session where
  cfg : Config.Layers
  workspaceConfig : IO.Ref Config.Layers
  sources : IO.Ref Sources
  edits : IO.Ref Edits
  control : InitChannel.Channel
  phase : IO.Ref Phase

def Session.interrupt (s : Session) : IO Unit :=
  s.phase.set .interrupted

private def bad := Failure.error "" "Invalid init module response"

private def send (s : Session) (data : Json) : Run Unit := do
  s.control.send data

private def exchange (s : Session) (data : Json) (completed := false) : Run Json := do
  send s data
  for _ in [:1000000] do
    match ← s.control.receive with
    | .payload (.arr [.str "config",.str method,.str key,src,handle,.bool flag]) =>
      let (next, reply) := query s.cfg (← s.edits.get) method key src handle.render.toNat?
      s.edits.set next
      s.workspaceConfig.modify (changeFlag · method key src flag)
      send s reply
    | .payload (.arr [.str "exit",.num value]) =>
      let some n := (Json.num value).render.toInt? | throw bad
      s.phase.set .reported
      send s (.num (.fromInt (InitChannel.listenerCode completed n)))
    | .payload (.arr [.str "error",.str code,.str message]) => throw (.error code message)
    | .payload frame => return frame
    | .invalid => throw bad
    | .closed =>
      s.phase.modify fun state => .closed (state matches .reported)
      throw .eof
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
  let some value ← Prompt.ask ask |
    s.interrupt
    throw .eof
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

private def release (s : Session) (code : Int) (completed : Bool) : IO Unit := do
  match ← (exchange s (.num (.fromInt code)) completed).run with
  | .error .eof => pure ()
  | _ => throw (IO.userError "Invalid init module exit response")

/-- One child owns the config object and imported JS modules of one init
    command. Control returns to Lean between every pair of directories. -/
def withSession (scope : InitChannel.Scope) (loaded : Loaded) (raw : List String)
    (action : Option Session → IO CLI.Result) : IO (Except Failure CLI.Result) := do
  let cfg := loaded.config
  let paths := loaded.paths
  unless ← isFile (cfg.string "init-module") do return .ok (← action none)
  if loaded.ctx.nodeExe == (← IO.appPath).toString then return .error (.error "" "Node executable not found")
  let env ← match ← Script.environment loaded (← Script.session "init") with
    | .error e => return .ok e
    | .ok env => pure env
  let entry := (env.lookup "npm_execpath").getD (← IO.appPath).toString
  let fields := Json.obj [("prefix",.str (paths.base cfg.isGlobal)),
    ("localPrefix",.str paths.localPrefix), ("globalPrefix",.str paths.globalPrefix)]
  let init := Json.obj [("fields",fields),("argv",.arr ((entry :: raw).map Json.str))]
  let phase ← IO.mkRef Phase.running
  let (result, status) ← InitChannel.withChild scope loaded.ctx env adapter fun control => do
    let s : Session := ⟨cfg,← IO.mkRef cfg,← IO.mkRef [],← IO.mkRef [],control,phase⟩
    control.send init
    let result ← action (some s)
    let state ← phase.get
    if let .closed _ := state then return (result,.closed)
    let completed := !(state matches .interrupted)
    let .ok (.arr [.str "status",.num value]) ← (exchange s .null).run |
      return (result,.cancel)
    let some requested := (Json.num value).render.toInt? | return (result,.cancel)
    let code := InitChannel.finalCode (if completed then result.exitCode else 0) requested
    let expected := InitChannel.processCode (InitChannel.listenerCode completed code)
    return ({result with exitCode := expected},.afterDisplay (release s code completed))
  let some status := status | return .ok result
  let .closed reported ← phase.get | return .error bad
  match status with
  | .exited code => return .ok {result with exitCode := (InitChannel.exitStatus (!reported) code).toUInt32}
  | .signaled n =>
    Posix.propagate n
    return .ok {result with exitCode := (128 + n).toUInt32}
  | .failed n => return .error (.error "" s!"Could not wait for init module: {n}")

end Vnpm.Runtime.InitModule
