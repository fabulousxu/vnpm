import Lean.Data.Json
import Vnpm.Runtime.SaveLock
import Vnpm.Runtime.Lockfile

namespace Tests.LockProbe

open Vnpm Vnpm.Lockfile

def error (err : Error) : Json :=
  .arr [if err.code.isEmpty then .null else .str err.code, .str err.message]

def describe (dir : String) (s : State) : Json :=
  let filename := if s.opened then Json.str (Config.Path.absolute dir s.options.filename) else .null
  let type := if s.opened then Json.str (if s.options.hidden then ".package-lock.json" else "package-lock.json") else .null
  let indent := (s.layout.map (fun style => Json.str style.indent)).getD (.num 2)
  let newline := (s.layout.getD {}).newline
  .arr [filename, type, .bool s.hasYarn, .bool s.loaded, .bool s.ancient, indent, .str newline,
    s.originalVersion.getD .null, s.version, s.extensions.getD .null, s.npmExtension.getD .null,
    (s.loadingError.map error).getD .null, s.data]

def run (raw : String) : IO Lean.Json := do
  let .ok options := Json.parse raw | throw <| IO.userError "invalid lock probe"
  let path := options.text "path"
  let opts : Options := {
    hidden := options.get "hidden" == .bool true,
    requested := (options.text "version").toNat? }
  let input ← Vnpm.Runtime.loadLock path (← Std.Internal.UV.System.osHomedir) opts
  let res := match input with
    | .ok state => describe path state
    | .error err => error err
  return .str res.render

def save (raw : String) : IO Lean.Json := do
  let .ok item := Json.parse raw | throw <| IO.userError "invalid save probe"
  let path := item.text "path"
  let opts : Options := {
    hidden := item.get "hidden" == .bool true
    requested := (item.text "version").toNat? }
  let file := System.FilePath.mk path / opts.filename
  let old ← if ← file.pathExists then pure (some (← IO.FS.readFile file)) else pure none
  let format ← match item.get "format" with
    | .bool false => pure Format.compact
    | .str indent => pure (.indent indent)
    | .num count => pure (.indent (Inspect.spaces count.mantissa.toNat))
    | _ => pure .inferLayout
  let state ← Vnpm.Runtime.loadLock path (← Std.Internal.UV.System.osHomedir) opts
  match state with
  | .error err => return .str (error err).render
  | .ok s =>
    let cwd := (← IO.Process.getCurrentDir).toString
    let log ← Vnpm.Runtime.savePackageLock path cwd s old format
    return Lean.toJson log

end Tests.LockProbe
