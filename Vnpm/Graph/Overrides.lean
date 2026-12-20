import Vnpm.Graph.Walk

namespace Vnpm.Graph.Overrides

def reference (pkg : Json) (name : String) : Option String :=
  ["devDependencies", "optionalDependencies", "dependencies", "peerDependencies"].findSome?
    fun k => (((pkg.get k).get name).string?).filter (!·.isEmpty)

def effective (root pkg : Json) (d : Dependency) : Except Error String := do
  let rule := (root.get "overrides").get d.name
  let value := rule.string?.getD (rule.text ".")
  if value.isEmpty || value == "*" then return d.rawSpec
  if value.startsWith "$" then
    let name := (value.drop 1).toString
    let some spec := reference root name <|> reference pkg name |
      throw ⟨"", "Unable to resolve reference " ++ value⟩
    return spec
  return value

def protect (direct : Bool) (d : Dependency) (spec : String) : Except Error Dependency :=
  if d.rawSpec == spec then .ok d
  else if direct && !spec.startsWith "$" then
    .error ⟨"EOVERRIDE", "Override for " ++ d.name ++ "@" ++ d.rawSpec ++
      " conflicts with direct dependency"⟩
  else .ok { d with original := some d.rawSpec, spec }

/-- Basic root overrides. Rebind only the nodes reachable from the root.
    Version-qualified and parent-specific selectors require ruleset propagation. -/
def applyRoot (tree : Tree) : Except Error Tree := do
  let some root := tree.node? "" | throw ⟨"", "missing graph root"⟩
  let rules := (root.pkg.get "overrides").fields
  if rules.isEmpty then return tree
  for (name, value) in rules do
    if name == "." then continue
    let .ok spec := Package.Spec.parse ⟨tree.opts.root, tree.opts.home⟩ name |
      throw ⟨"", "Override without name: " ++ name⟩
    if spec.request.name.isNone then throw ⟨"", "Override without name: " ++ name⟩
    if spec.request.name != some name || value.fields.any (·.1 != ".") then
      throw ⟨"EUNSUPPORTED", "unsupported override selector: " ++ name⟩
  let reached ← Walk.reachable tree [""]
  let mut nodes := tree.nodes
  for n in tree.all do
    if !reached.contains n.location then continue
    let deps ← n.deps.mapM fun d => do
      protect n.isRoot d (← effective root.pkg n.pkg d)
    nodes := nodes.insert n.location {n with deps}
  return Tree.connect { tree.toIndex with nodes }

end Vnpm.Graph.Overrides
