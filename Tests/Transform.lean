import Lean.Data.Json
import Vnpm.Package.Transform

namespace Tests.Transform

open Vnpm Vnpm.Package.Transform

def probe (s : String) : IO Lean.Json := do
  let .ok input := Json.parse s | throw (IO.userError "invalid transform probe")
  let response := match input.text "mode" with
    | "throw" => Response.threw (input.text "message")
    | "promise" => Response.promise
    | _ => Response.value (input.get "out")
  match Vnpm.Package.Transform.apply (input.get "pkg") response with
  | .error e => return Lean.toJson [e.code,e.message]
  | .ok none => return .null
  | .ok (some a) => return .arr #[.str a.pkg.render,Lean.toJson (a.provenance.map (·.render))]

def run : IO Unit := do
  let pkg := Json.obj [("name",.str "x"),("dependencies",.obj [("z",.str "1"),("b",.str "*")])]
  let out := Json.obj [("dependencies",.obj [("c",.str "1"),("z",.str "2")])]
  let .ok (some a) := Vnpm.Package.Transform.apply pkg (.value out) |
    throw (IO.userError "transform did not apply")
  unless a.pkg.get "name" == .str "x" && a.pkg.get "dependencies" == out.get "dependencies" &&
      a.provenance.map (·.get "dependencies") == some (.arr (["b","c","z"].map Json.str)) do
    throw (IO.userError "wrong replacement or provenance")
  let .ok none := Vnpm.Package.Transform.apply pkg (.value (.obj [])) |
    throw (IO.userError "empty result changed manifest")
  let .error err := Vnpm.Package.Transform.apply pkg (.value (out.set "scripts" (.obj []))) |
    throw (IO.userError "accepted scripts modification")
  unless err.code == "ENPMEXTENSIONFIELD" do throw (IO.userError "wrong error")
  let .error err := Vnpm.Package.Transform.apply pkg (.value (out.set "peerDependenciesMeta"
      (.obj [("c",.arr [])]))) | throw (IO.userError "invalid peer metadata")
  unless err.code == "ENPMEXTENSIONVALUE" do throw (IO.userError "unexpected metadata error")
  unless identity (pkg.set "_integrity" (.str "id")) == "id" && identity pkg == ":x@" do
    throw (IO.userError "wrong extension memo key")
  let .ok (some value,cached) := Memo.empty.record pkg (.value out) true |
    throw (IO.userError "missing cached transform")
  let .ok (_,after) := cached.record pkg (.value (.obj [])) false |
    throw (IO.userError "staleness probe failed")
  let some (some entry) := after.entries[identity pkg]? |
    throw (IO.userError "probe replaced a cached change")
  unless entry.pkg == value.pkg do throw (IO.userError "cached package changed")
  let .ok (none,negative) := Memo.empty.record pkg (.value (.obj [])) true |
    throw (IO.userError "no-change result missing")
  unless negative.entries.contains (identity pkg) do throw (IO.userError "no-change result not cached")
  let .error _ := negative.record pkg (.threw "failed") true |
    throw (IO.userError "exception passed validation")
  IO.println "Manifest transform replacement, provenance, memo identity and validation passed."

end Tests.Transform
