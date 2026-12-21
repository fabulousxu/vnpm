import Lean.Data.Json
import Vnpm.Package.Extensions
import Vnpm.Runtime.Digest

namespace Tests.Extensions

open Vnpm Vnpm.Package.Extensions

def error (e : Error) : Lean.Json := Lean.toJson [e.code, e.message]

def probe (s : String) : IO Lean.Json := do
  let .ok d := Json.parse s | throw (IO.userError "invalid extension probe")
  let table ← match compile (d.get? "rules") with
    | .error e => return error e
    | .ok table => pure table
  let raw := table.raw.map canonical
  let hash ← raw.mapM fun text => do
    return (← Runtime.measure .sha512 text.toUTF8).render
  let selectors := table.rules.map fun r =>
    Lean.Json.arr #[.str r.key, .str r.name, Lean.toJson r.range]
  let replies := (d.get "pkgs").items.map fun pkg =>
    let name := pkg.text "name"
    let version := pkg.text "version" "undefined"
    let hit := table.wouldMatch name version
    let applied := match table.apply pkg with
      | .error e => error e
      | .ok a => Lean.Json.arr #[.str a.pkg.render, Lean.toJson (a.provenance.map (·.render))]
    Lean.Json.arr #[.bool hit, applied]
  return .arr #[Lean.toJson raw, Lean.toJson hash, .arr selectors.toArray, .arr replies.toArray]

def run : IO Unit := do
  let raw := Json.obj [("x@^1", .obj [("dependencies", .obj [("a", .str "2")])])]
  let .ok table := compile (some raw) | throw (IO.userError "valid selector rejected")
  let x := Json.obj [("name", .str "x"), ("version", .str "1.1.0")]
  let .ok changed := table.apply x | throw (IO.userError "could not extend package")
  unless (changed.pkg.get "dependencies").text "a" == "2" && changed.provenance.isSome do
    throw (IO.userError "extension not recorded")
  let .error e := table.apply changed.pkg | throw (IO.userError "overwrote dependency")
  unless e.code == "EEXTENSIONDUPDEP" do throw (IO.userError "extension error")
  let .ok untouched := table.apply (x.set "version" (.str "2.0.0")) |
    throw (IO.userError "version excluded")
  unless untouched.provenance.isNone do throw (IO.userError "spurious provenance")
  IO.println "Package extension application, overlap and version boundaries passed."

end Tests.Extensions
