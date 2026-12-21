import Lean.Data.Json
import Vnpm.Runtime.PublishManifest

namespace Tests.PublishManifest

open Vnpm Package.PublishManifest

def check (text : String) : IO Lean.Json := do
  let .ok info := Json.parse text | throw (IO.userError "invalid publish manifest case")
  let root := info.text "root"
  let some input ← Runtime.Publishing.regular root "package.json" | throw (IO.userError "no manifest")
  let .ok pkg := Json.parseFile input | throw (IO.userError "invalid package.json")
  let builtins := (info.get "builtins").items.filterMap Json.string?
  let (r,warnings) ← Runtime.Publishing.inspect root pkg builtins
  return match r with
    | .error msg => Lean.toJson [Lean.toJson "error",Lean.toJson msg,Lean.toJson warnings]
    | .ok p => Lean.toJson [Lean.toJson "ok",Lean.toJson p.manifest.render,Lean.toJson warnings,
        Lean.toJson p.corrections]

def run : IO Unit := do
  let pkg := Json.obj [("name",.str "@s/p"),("version",.str "1.2.3"),("_cache",.str "hidden")]
  let .ok loaded := discover pkg {
    authors := some "# heading\n  Ada <dev@example.invalid>\n"
    readme := some ("README.md","# title\n\nDescription\nline two\n\nmore")
    files := ["binding.gyp"], declarations := true} | throw (IO.userError "metadata discovery")
  let .ok out := finish loaded | throw (IO.userError "manifest preparation")
  unless (out.get? "_cache").isNone && out.text "_id" == "@s/p@1.2.3" &&
      out.text "description" == "Description line two" && out.text "types" == "./index.d.ts" &&
      (out.get "scripts").text "install" == "node-gyp rebuild" &&
      (out.get "contributors").items.length == 1 do throw (IO.userError "publish metadata fields")
  for bad in ["/tmp/x","HEAD","../config","refs/../../x","refs/heads/../x","refs//x","refs/link\\x"] do
    if Runtime.Publishing.refName bad then throw (IO.userError "invalid git reference accepted")
  IO.println "Release README, author, types, binding and Git reference checks passed."

end Tests.PublishManifest
