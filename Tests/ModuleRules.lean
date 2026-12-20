import Vnpm.Proofs.ModuleRules

namespace Tests.ModuleRules

open Vnpm Vnpm.Graph Vnpm.Resolver.ModuleRules

def run : IO Unit := do
  let pkg := Json.obj [("name",.str "app"),("dependencies",.obj [("a",.str "*")])]
  let provenance := Json.obj [("extensionPoint",.str "transformManifest"),("dependencies",.arr [.str "b"])]
  let lock := Json.obj [("lockfileVersion",.num 4),
    ("packages",.obj [("",pkg.set "npmExtensionHash" (.str "old"))])]
  let .ok disk := Lockfile.load {} {data := lock,loaded := true} | throw (IO.userError "invalid test lock")
  let base : Options := {root := "/project",home := "/home"}
  let root := Node.create base.root "" pkg
  let dep := Node.create base.root "node_modules/a" (.obj [("name",.str "a")])
  let old := {dep with moduleApplied := some provenance}
  let .ok tree := Tree.build base [root,dep] | throw (IO.userError "invalid test tree")
  let some placed := tree.node? dep.location | throw (IO.userError "missing dependency")
  let stale := plan false disk (some "new")
  unless action stale root == .keep && action stale placed == .probe &&
      action stale {placed with link := some "src"} == .keep &&
      action stale {placed with workspace := true} == .keep &&
      action stale {placed with moduleApplied := some provenance} == .refetch &&
      action (plan false disk none) placed == .keep &&
      action (plan false disk (some "old")) placed == .keep &&
      plan true disk none == ⟨some "old",false⟩ do
    throw (IO.userError "extension refresh decision")
  let calls ← IO.mkRef 0
  let probe : Callback IO := fun p => do
    unless p == placed.pkg do throw (IO.userError "unexpected manifest")
    calls.modify (· + 1)
    return .ok (some ⟨p,some provenance⟩)
  let .ok dropped ← (refresh tree stale probe).run | throw (IO.userError "probe failed")
  unless dropped.nodes.contains "" && !dropped.nodes.contains dep.location && (← calls.get) == 1 do
    throw (IO.userError "probe was installed or never ran")
  let .ok previous := Tree.build base [root,old] | throw (IO.userError "invalid old tree")
  let .ok removed ← (refresh previous (plan false disk none) probe).run |
    throw (IO.userError "removal failed")
  unless !removed.nodes.contains dep.location && (← calls.get) == 1 do
    throw (IO.userError "probe called for removed extension")
  let bad : Callback IO := fun _ => pure (.error ⟨"ENPMEXTENSIONTHROW","test"⟩)
  let .error e ← (refresh tree stale bad).run | throw (IO.userError "probe error ignored")
  unless e.code == "ENPMEXTENSIONTHROW" do throw (IO.userError "unexpected probe error")
  IO.println "Extension refresh honors locked provenance, skips links and propagates probe failure."

end Tests.ModuleRules
