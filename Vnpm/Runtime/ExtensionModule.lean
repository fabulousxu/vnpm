import Vnpm.Runtime.ExtensionHash
import Vnpm.Runtime.Stamp
import Vnpm.Package.Transform

namespace Vnpm.Runtime.ExtensionModule

open Graph.Extension Package.Transform Package.Extensions

/-- JavaScript is a project-supplied callback. This adapter loads it once
    and serializes observations. Lean checks all data before it can replace
    manifest fields. A new JSON request gives the callback a private copy. -/
private def adapter := r#"
const { createInterface } = require('node:readline')
const { pathToFileURL } = require('node:url')
const [mark, root, file, hash, point, silly] = process.argv.splice(1)
const send = obj => process.stdout.write(mark + JSON.stringify(obj) + '\n')
const log = message => {
  if (silly === 'true') console.error('npm silly npm-extension', message)
}
async function main () {
  let transform
  try {
    const mod = file.endsWith('.mjs')
      ? await import(pathToFileURL(file).href + '?h=' + hash)
      : require(file)
    transform = mod?.transformManifest ?? mod?.default?.transformManifest
    send({kind: typeof transform === 'function' ? 'ready' : 'shape'})
  } catch (e) {
    send({kind:'error', code:e?.code, message:String(e?.message ?? e)})
  }
  const lines = createInterface({input:process.stdin, crlfDelay:Infinity})
  for await (const line of lines) {
    if (line === '') break
    const pkg = JSON.parse(line)
    try {
      const value = transform(pkg, {root, log, extensionPoint:point})
      if (typeof value?.then === 'function') {
        send({kind:'promise'})
      } else {
        send({kind:'return', value})
      }
    } catch (e) {
      send({kind:'throw', message:String(e?.message)})
    }
  }
  process.stdin.destroy()
}
main().catch(e => { console.error(e); process.exitCode = 1; process.stdin.destroy() })
"#

structure Session where
  hash : String
  token : String
  input : IO.FS.Handle
  output : IO.FS.Handle
  memo : IO.Ref Memo

def failure (why : String) : Error := ⟨"ENPMEXTENSION", ".npm-extension: " ++ why⟩

private def forward (text : String) : IO Unit := do
  if !text.isEmpty then
    let stdout ← IO.getStdout
    stdout.putStr text
    stdout.flush

/-- Do not consume module output as a response. The token delimits even
    a frame preceded by console output with no trailing newline. -/
private def read (s : Session) : IO (Except Error Json) := do
  for _ in [:1000000] do
    let line ← s.output.getLine
    if line.isEmpty then return .error (failure "unexpected end of module output")
    match line.splitOn s.token with
    | [_] => forward line
    | [before,frame] =>
      forward before
      return (Json.parse frame).mapError fun _ => failure "invalid module response"
    | _ => return .error (failure "ambiguous module response")
  return .error (failure "excessive module output")

def Session.run (s : Session) (pkg : Json) (memoize := true) : IO (Except Error (Option Applied)) := do
  if !Package.Update.truthy (pkg.get "name") then return .ok none
  let key := identity pkg
  let memo ← s.memo.get
  if let some result := memo.entries[key]? then return .ok result
  s.input.putStrLn pkg.render
  s.input.flush
  let frame ← match ← read s with
    | .error e => return .error e
    | .ok f => pure f
  let response ← match frame.text "kind" with
    | "return" => pure (Response.value (frame.get "value"))
    | "throw" => pure (.threw (frame.text "message"))
    | "promise" => pure .promise
    | _ => return .error (failure "unknown module response")
  match memo.record pkg response memoize with
  | .error e => return .error e
  | .ok (result,next) =>
    s.memo.set next
    return .ok result

private def ready (s : Session) : IO (Except Error Unit) := do
  let frame ← read s
  return do
    let msg ← frame
    match msg.text "kind" with
    | "ready" => pure ()
    | "shape" => throw shape
    | "error" => throw ⟨msg.text "code",msg.text "message"⟩
    | _ => throw (failure "invalid module handshake")

private def launch (root path hash : String) (host : Host)
    (f : Option Session → IO (Except Error α)) : IO (Except Error α) := do
  if host.executable == (← IO.appPath).toString then
    return .error (failure "Node executable not found")
  let token := "vnpm-" ++ (← uuid) ++ ":"
  let child ← IO.Process.spawn {
    cmd := host.executable
    args := #["--no-global-search-paths","--input-type=commonjs","-e",adapter,
      token,root,path,hash,point,toString host.silly]
    env := #[("NODE_OPTIONS",none),("NODE_PATH",none)]
    stdin := .piped, stdout := .piped }
  let s : Session := ⟨hash,token,child.stdin,child.stdout,← IO.mkRef Memo.empty⟩
  try
    let result ← match ← ready s with
      | .error e => pure (.error e)
      | .ok _ => f (some s)
    if (← child.tryWait).isNone then
      s.input.putStrLn ""
      s.input.flush
    forward (← s.output.readToEnd)
    let code ← child.wait
    if code != 0 then return .error (failure s!"module process exited with code {code}")
    return result
  finally
    if (← child.tryWait).isNone then
      let _ ← child.kill.toBaseIO
      let _ ← child.wait

/-- An executable is provided only for project roots. Inventory scans
    of third-party sources retain the non-executing discovery policy. -/
def withSession (root : String) (opts : Settings) (host : Option Host)
    (f : Option Session → IO (Except Error α)) : IO (Except Error α) := do
  if opts.ignore then return ← f none
  let some host := host | do
    if let .error e ← Extension.check root opts then return .error e
    return ← f none
  let path ← match ← Extension.discover root opts.file with
    | .error e => return .error e
    | .ok none => return ← f none
    | .ok (some path) => pure path
  let hash ← match ← Extension.fingerprint root opts.file with
    | .error e => return .error e
    | .ok none => return .error (failure "file disappeared before loading")
    | .ok (some hash) => pure hash
  launch root path hash host f

end Vnpm.Runtime.ExtensionModule
