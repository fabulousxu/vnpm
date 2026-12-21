import Lean.Data.Json
import Vnpm.Audit.Advisory

namespace Tests.Advisory

open Vnpm Audit

def row (a : Audit.Advisory) (src : Json) (d : Json) : Lean.Json :=
  let tests := (d.get "test").items.map fun p =>
    a.test (p.text "v") (p.get "spec").string?
  let x := a.exposure
  let choices := (d.get "specs").items.map fun p =>
    match Ranges.parse (p.string?.getD "") with
    | none => true
    | some r => x.unavoidable r
  .arr #[.str (Audit.Advisory.identity a.name src),.str a.json.render,.bool a.updated,
    .str a.via.render,.str (Ranges.simplify a.versions a.range),Lean.toJson tests,Lean.toJson choices]

def calculate (d : Json) : Except String (Array Lean.Json) := do
  let mut out := #[]
  let mut parent := none
  let mut src := d.get "source"
  for item in (d.get "chain").items do
    let pack := item.get "pack"
    let name := item.text "name"
    let id := item.text "id"
    let cached ← match item.get? "old" with
      | none => pure (item.get "cached" (.obj []))
      | some p => returnOrError name id src p parent
    let a ← Audit.Advisory.load name id src pack parent cached
    out := out.push (row a src item)
    src := a.json
    parent := some a
  return out
where
  returnOrError name id src p parent := do
    let a ← Audit.Advisory.load name id src p parent
    pure a.json

def probe (raw : String) : Lean.Json := Id.run do
  let .ok doc := Vnpm.Json.parse raw | return .null
  match calculate doc with
  | .ok out => return .arr out
  | .error msg => return .str msg

def run : IO Unit := do
  let pkg := Json.obj [("name",.str "p"),("versions",.obj
    (["1.0.0","1.0.1","1.0.2","2.0.0"].map fun v => (v, .obj [])))]
  let src := Json.obj [("id",.num 42),("vulnerable_versions",.str "1.0.0 || 1.0.2")]
  let .ok a := Audit.Advisory.load "p" "first" src pkg | throw (IO.userError "audit releases")
  unless a.test "1.0.1" && !a.policy.check none "1.0.1" && !a.test "2.0.0" do
    throw (IO.userError "calculator's contiguous minor inference")
  unless a.exposure.applies false (some "1") && !a.exposure.applies false (some "*") &&
      a.exposure.applies true (some "*") && a.exposure.applies false (some "3") &&
      !a.exposure.applies false none do throw (IO.userError "audit dependency decisions")
  let .ok reuse := Audit.Advisory.load "p" "first" src pkg none a.json |
    throw (IO.userError "cannot reuse advisory")
  unless !reuse.updated && reuse.json == a.json do throw (IO.userError "audit cache stability")
  let .error _ := Audit.Advisory.load "other" "first" src pkg |
    throw (IO.userError "accepted incorrect packument")
  let .error _ := Audit.Advisory.load "p" "second" src pkg none a.json |
    throw (IO.userError "accepted incorrect advisory")
  let .ok fresh := Audit.Advisory.load "p" "first" (src.set "severity" (.str "low")) pkg none a.json |
    throw (IO.userError "changed severity")
  unless fresh.updated && fresh.severity == .low do throw (IO.userError "stale advisory severity")

end Tests.Advisory
