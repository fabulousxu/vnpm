import Vnpm.Graph.Query.Evaluate
import Vnpm.Data.Binary
import Vnpm.Package.License

namespace Vnpm.Graph.Sbom

open Package

structure Options where
  omitted : List String := []
  workspaces : Bool := true
  members : List String := []
  virtual : Bool := false
  purpose : String := "library"
  deriving Repr

structure Stamp where
  uuid : String
  time : String
  toolVersion : String
  deriving Repr

def selector (o : Options) : String :=
  let filters := String.join (o.omitted.map fun name => ":not(." ++ name ++ ")")
  let query := if !o.workspaces then
      ":root > :not(.workspace)" ++ filters ++ ",:root > :not(.workspace) *" ++ filters ++ ",:extraneous"
    else if !o.members.isEmpty then
      String.intercalate "," (o.members.map (fun name => "#" ++ name ++ ",#" ++ name ++ " *" ++ filters))
    else ":root *" ++ filters ++ ",:extraneous"
  ":root," ++ query

def problem (t : Tree) (src : Node) (e : Edge) : Option String := do
  match e.problem with
  | some .missing =>
    guard (!e.kind.isOptional)
    return s!"missing: {e.name}@{e.spec}, required by {src.pkgid}"
  | some .invalid =>
    let dest ← e.dest.bind t.node?
    let spec := if e.spec.isEmpty then "*" else e.spec
    return s!"invalid: {dest.pkgid}, {spec} required by {src.pkgid}"
  | _ => none

def errors (t : Tree) (nodes : List Node) : List String :=
  (nodes.flatMap fun n => (t.edgesOut n.location).filterMap (problem t n)).eraseDups

structure Inventory where
  tree : Tree
  root : Node
  nodes : List Node
  selected : Locations
  links : Map (List String)

def validate (ctx : Graph.Query.Context) (nodes : List Node) : Except Error Inventory := do
  let issues := errors ctx.tree nodes
  if !issues.isEmpty then throw ⟨"ESBOMPROBLEMS", String.intercalate "\n" issues⟩
  let some root := nodes.find? Node.isRoot | throw ⟨"", "missing SBOM root"⟩
  return { tree := ctx.tree, root, nodes, selected := .ofList (nodes.map (·.location)), links := ctx.links }

def inventory (tree : Tree) (o : Options) : Except Error Inventory := do
  let ctx := Graph.Query.context tree o.virtual
  let selected ← Graph.Query.select ctx "" (selector o)
  validate ctx (selected.filterMap tree.node?)

def Inventory.edges (inv : Inventory) (node : Node) : List (Edge × Node) :=
  (inv.tree.edgesOut node.location).filterMap fun e => do
    let dest ← e.dest
    guard (inv.selected.contains dest)
    let item ← inv.tree.node? dest
    return (e, item)

def unique (key : Node → String) (nodes : List Node) : List Node := Id.run do
  let mut seen : Locations := {}
  let mut result := #[]
  for node in nodes do
    let id := key node
    if seen.contains id then continue
    seen := seen.insert id
    result := result.push node
  return result.toList

def Inventory.children (inv : Inventory) (key : Node → String) :=
  unique key (inv.nodes.filter (fun n => !n.isRoot && !n.isLink))

def licenseName (j : Json) : String :=
  if let .obj _ := j then j.text "type" else j.string?.getD ""

def license (pkg : Json) : String :=
  let l := pkg.get "license"
  if Update.truthy l then licenseName l
  else String.intercalate " OR " (((pkg.get "licenses").items.map licenseName).filter (!·.isEmpty))

def parseSpec (opts : Graph.Options) (s : String) : Except Error Spec.Result :=
  (Spec.parse ⟨opts.root, opts.home⟩ s).mapError (fun e => ⟨e.code, e.message⟩)

def purl (opts : Graph.Options) (n : Node) : Except Error String := do
  let spec ← parseSpec opts n.pkgid
  let result := match spec.source with
    | .alias req constraint => Spec.purl req constraint.type Spec.defaultRegistry
    | _ => spec.purl
  let url ← result.mapError fun e => (⟨e.code, e.message⟩ : Error)
  if !n.resolved.isEmpty && (parseSpec opts n.resolved).toOption.any (·.type == "git") then
    return url ++ "?vcs_url=" ++ Uri.escape n.resolved "\"#$%&+,/:;<=>?@[\\]^`{|}"
  return url

def checksum (s : String) : String × String :=
  let token := (s.splitOn "?").headD ""
  let algorithm := (token.takeWhile (· != '-')).toString
  if algorithm.isEmpty || algorithm.length + 1 ≥ token.length then ("", "")
  else (algorithm, Binary.hex (Binary.displayBase64 (token.drop (algorithm.length + 1)).toString))

end Vnpm.Graph.Sbom
