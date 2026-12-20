import Vnpm.Graph.Virtual

namespace Vnpm.Graph.Actual

open Config Package

def consistent (installed locked : String) : Bool :=
  installed.isEmpty || locked.isEmpty || installed == locked

def fixed (root resolved : String) : String :=
  if resolved.startsWith "file:" then "file:" ++ Path.absolute root (resolved.drop 5).toString
  else resolved

/-- A matching lock may supply missing metadata. Never replace a known digest
    or copy resolution data across incompatible versions. -/
def decorate (root : String) (info : Json) (n : Node) : Node :=
  let version := info.text "version"
  let integrity := info.text "integrity"
  let resolved := fixed root (info.text "resolved")
  if consistent n.version version && consistent n.integrity integrity && consistent n.resolved resolved then
    { n with integrity := if n.integrity.isEmpty then integrity else n.integrity
             resolved := if n.resolved.isEmpty && !n.isLink then resolved else n.resolved }
  else n

def observed (opts : Options) (loc real : String) (pkg : Json) (error : Option Error := none) :
    Node :=
  let dest := if loc == real then none else some real
  let n := Node.create opts.root loc (Normalize.common pkg true) dest
  { n with error, inStore := !loc.isEmpty && n.realpath.contains "/node_modules/.store/" }

def globalPackage (nodes : List Node) : Json :=
  let deps := nodes.filterMap fun n => do
    guard (n.location == Location.dependency "" n.name)
    return (n.name, Json.str (if n.isLink then "file:" ++ n.realpath else "*"))
  .obj [("dependencies", Json.object deps)]

def records (opts : Options) (nodes : List Node) (packages : Json) : List Node :=
  if opts.global then
    let pkg := globalPackage nodes
    nodes.map fun n => if n.isRoot then { n with pkg } else n
  else
    let locked := Std.HashMap.ofList packages.fields
    nodes.map fun n => decorate opts.root (locked[n.location]?.getD .null) n

def build (opts : Options) (nodes : List Node) (packages : Json) : Except Error Tree := do
  let tree ← Tree.build opts (records opts nodes packages) packages
  Flags.calculate (← Overrides.applyRoot tree)

end Vnpm.Graph.Actual
