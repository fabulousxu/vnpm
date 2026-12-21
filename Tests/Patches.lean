import Lean.Data.Json
import Vnpm.Runtime.Patches

namespace Tests.Patches

open Vnpm Vnpm.Resolver.Patches

def probe (text : String) : Lean.Json := Id.run do
  let .ok d := Json.parse text | return .null
  let rules := ((d.get "rules").items.filterMap Json.string?).map (selector · .null)
  let names := rules.map fun r => Lean.Json.arr #[.str r.name, Lean.toJson r.spec]
  let result := match choose rules (d.text "name") (d.text "version") with
    | .ok hit => Lean.toJson (hit.map (·.key))
    | .error e => Lean.toJson [e.code, e.message]
  return .arr #[.arr names.toArray, result]

def run : IO Unit := do
  let rules := ["pkg", "pkg@>=1 <2", "pkg@>=1.5 <3"].map (selector · .null)
  let .error e := choose rules "pkg" "1.6.0" | throw (IO.userError "missed ambiguity")
  unless e.code == "EPATCHAMBIGUOUS" do throw (IO.userError "wrong ambiguity")
  let .ok (some winner) := choose (rules ++ [selector "pkg@1.6.0" .null]) "pkg" "1.6.0" |
    throw (IO.userError "no exact override")
  unless winner.key == "pkg@1.6.0" do throw (IO.userError "exact priority lost")
  for path in ["", ".", "..", "../pkg.patch", "..hidden", "patches/../../pkg.patch", "/outside"] do
    let .error err := validate "/app" path | throw (IO.userError "accepted escaping patch")
    unless err.code == "EPATCHUNSAFE" do throw (IO.userError "wrong patch path error")
  let .ok valid := validate "/app" "patches/dir/../x.patch" | throw (IO.userError "nested path")
  unless valid == "/app/patches/x.patch" do throw (IO.userError "wrong canonical path")
  IO.println "Patch selector conflict, exact priority and path containment passed."

end Tests.Patches
