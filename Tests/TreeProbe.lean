import Lean.Data.Json
import Vnpm.Runtime.Actual
import Vnpm.Runtime.Virtual
import Vnpm.Graph.Overrides
import Vnpm.Graph.Flags
import Vnpm.Graph.Tree
import Vnpm.Resolver.Relations
import Tests.GraphProbe

namespace Tests.TreeProbe

open Vnpm Vnpm.Graph

def error (e : Graph.Error) : Lean.Json := Lean.toJson [e.code, e.message]

def render (tree : Tree) (withFlags := false) (includePackage := false)
    (actual := false) : Lean.Json :=
  let nodes := if actual then tree.all.mergeSort (fun a b => a.location <= b.location) else tree.all
  Lean.toJson <| nodes.map fun n =>
    let outgoing := (tree.edgesOut n.location).map fun e =>
      Lean.Json.arr #[.str e.name, .str e.kind.label, .str e.spec, .str e.rawSpec, Lean.toJson e.accept,
        Lean.toJson e.dest, Lean.toJson (e.problem.map Problem.label)]
    let incoming := (tree.edgesIn n.location).map fun e => e.src ++ "|" ++ e.name
    let f := tree.flagsAt n.location
    let flags := if withFlags then [f.extraneous, f.dev, f.optional, f.devOptional, f.peer] else []
    Lean.Json.arr #[.str n.location, .str n.name, .str n.packageName, .str n.version, .str n.pkgid,
      Lean.toJson n.parent, Lean.toJson n.fsParent, .str n.target, .str n.resolved, .str n.integrity,
      .bool n.workspace, Lean.toJson outgoing, Lean.toJson (incoming.mergeSort (· ≤ ·)), Lean.toJson flags, if includePackage then .str n.pkg.render else .null,
      if actual then Lean.toJson (n.error.toList.map error) else .null,
      if actual then Lean.toJson [n.dummy, n.inStore] else .null]

def assemble (d : Json) (root := "/p") : Except Graph.Error Tree := do
  let opts : Graph.Options := {
    root, home := "/home", legacyPeerDeps := GraphProbe.flag d "legacy"
    installLinks := GraphProbe.flag d "install" }
  let opts := opts.withWorkspaceMap ((d.get "ws").fields.map fun (name,path) => (name,path.string?.getD ""))
  let mut nodes := #[]
  for (loc, pkg) in (d.get "nodes").fields do
    let n := Node.create opts.root loc (Package.Normalize.common pkg true)
    nodes := nodes.push { n with resolved := pkg.text "resolved", integrity := pkg.text "integrity" }
  for (loc, target) in (d.get "links").fields do
    let some dst := target.string? | throw ⟨"", "invalid test link"⟩
    let pkg := (d.get "nodes").get dst
    nodes := nodes.push (Node.create opts.root loc (Package.Normalize.common pkg true) (some dst))
  Tree.build opts nodes.toList

/-- case-insensitive-map.js constructor, get and key order using the
    real workspace assignment, graph lookup and declaration paths. -/
def slotPair (text : String) : Lean.Json := Id.run do
  let .ok (.arr [.str a,.str b,_]) := Json.parse text | return .null
  let opts : Graph.Options := {root := "/p", home := "/home"}
  let opts := opts.withWorkspaceMap [(a,"/p/one"),("spacer","/p/two"),(b,"/p/three")]
  let .ok tree := Tree.build opts [Node.create "/p" "" (.obj [])] | return .null
  let get := fun key => Lean.toJson ((Resolver.edge? tree "" key).map (·.spec))
  return .arr #[get a, get b, Lean.toJson ((tree.edgesOut "").map (·.name))]

def check (text : String) : Lean.Json := Id.run do
  let .ok d := Json.parse text | return .null
  match assemble d with
  | .error e => return error e
  | .ok tree => return render tree

def withFlags (text : String) : Lean.Json := Id.run do
  let .ok d := Json.parse text | return .null
  match (assemble d).bind Flags.calculate with
  | .error e => return error e
  | .ok tree => return render tree true

def overridden (text : String) : Lean.Json := Id.run do
  let .ok d := Json.parse text | return .null
  match (assemble d).bind Overrides.applyRoot with
  | .error e => return error e
  | .ok tree => return render tree

end Tests.TreeProbe

namespace Tests.TreeProbe

open Vnpm Vnpm.Graph

def actual (text : String) : IO Lean.Json := do
  let .ok d := Json.parse text | throw (IO.userError "invalid graph request")
  let opts : Graph.Options := {
    root := d.text "path", home := ← Std.Internal.UV.System.osHomedir
    legacyPeerDeps := GraphProbe.flag d "legacy", installLinks := GraphProbe.flag d "install"
    global := GraphProbe.flag d "global" }
  match ← Vnpm.Runtime.loadActual opts {} (GraphProbe.flag d "force") with
  | .error e => return error e
  | .ok tree => return render tree true true true

def virtual (text : String) : IO Lean.Json := do
  let .ok d := Json.parse text | throw (IO.userError "invalid graph request")
  let opts : Graph.Options := {
    root := d.text "path", home := ← Std.Internal.UV.System.osHomedir
    legacyPeerDeps := GraphProbe.flag d "legacy", installLinks := GraphProbe.flag d "install" }
  match ← Vnpm.Runtime.loadVirtual opts with
  | .error e => return error e
  | .ok tree => return render tree true true

end Tests.TreeProbe
