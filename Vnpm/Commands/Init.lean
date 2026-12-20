import Vnpm.Runtime.PackageFacts
import Vnpm.Runtime.Write

namespace Vnpm.InitCommand

open CLI Config Package Vnpm.Runtime

def failure (cfg : Layers) (error : Result) : Result :=
  if cfg.flag "json" then error else { error with stdout := "\n" ++ error.stdout }

def write (path : System.FilePath) (existing : Option Document) (pkg : Json) : IO Unit :=
  match existing with
  | some old => do
    if let some content := old.write? pkg then updateFile path old.raw content
  | none => replaceFile path none (pkg.render "  " ++ "\n") none

def baseData (data : Json) : Except String Json :=
  if !Update.truthy data then .error "Can not normalize without content"
  else match data with
  | .obj _ => .ok data
  | .arr _ => .ok (.obj (Update.entries data))
  | _ => .error ("Cannot use 'in' operator to search for 'bundleDependencies' in " ++ Inspect.asString data)

def initOne (cfg : Layers) (dir : String) : IO Result := do
  let path := System.FilePath.mk dir / "package.json"
  let fail := fun msg => failure cfg (commandError cfg "" msg)
  try
    let existing ← match ← path.symlinkMetadata.toBaseIO with
      | .error (.noFileOrDirectory ..) => pure none
      | .error e => throw e
      | .ok _ =>
        match ← readDocument cfg dir with
        | .error err => return failure cfg err
        | .ok doc => pure (some doc)
    let original := (existing.map (·.content)).getD (.obj [])
    let pkg ← match baseData original with
      | .error msg => return fail msg
      | .ok data => pure (Init.initial (← normalizedPackage dir data))
    let facts ← initFacts dir pkg
    let draft ← match Init.template cfg facts pkg with
      | .error msg => return fail msg
      | .ok draft => pure draft
    let hasDts ← (System.FilePath.mk dir / Init.declarations (draft.text "main")).pathExists
    let pkg ← match Init.finish facts draft hasDts with
      | .error msg => return fail msg
      | .ok final => pure final
    write path existing pkg
    let preview := match original with
      | .arr _ => original
      | _ => pkg
    return { stdout := s!"Wrote to {path}:\n\n{preview.render "  "}\n\n\n" }
  catch e => return fail e.toString

def run (loaded : Loaded) (args : List String) : IO Result := do
  let cfg := loaded.config
  if !args.isEmpty then return .failure "vnpm: external initializers are not implemented"
  if !(cfg.flag "yes" || cfg.flag "force") then
    return .failure "vnpm: interactive init is not implemented"
  if Workspaces.requested cfg then return .failure "vnpm: workspace initialization is not implemented"
  if ← isFile (cfg.string "init-module") then return .failure "vnpm: custom init modules are not supported"
  initOne cfg loaded.ctx.cwd

end Vnpm.InitCommand
