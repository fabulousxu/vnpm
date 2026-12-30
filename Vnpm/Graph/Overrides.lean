import Vnpm.Graph.Bundle

namespace Vnpm.Graph.Overrides

def referenceFields := ["devDependencies", "optionalDependencies", "dependencies", "peerDependencies"]

def reference (pkg : Json) (name : String) : Option String :=
  referenceFields.findSome?
    fun k => (((pkg.get k).get name).string?).filter (!·.isEmpty)

def effective (root pkg : Json) (d : Dependency) (value : String) : Except Error String := do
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

abbrev Paths := Map OverrideSet.Path

def touches (tree : Tree) (t : OverrideSet.Table) (path : OverrideSet.Path) (target : String) :
    Except Error Bool := do
  for loc in ← Walk.reachable tree [target] do
    for e in tree.edgesOut loc do
      let p ← t.edgeRule path e.toDependency
      if (t.get? p).any (·.name == e.name) then return true
  return false

def combine (t : OverrideSet.Table) (prior : Option OverrideSet.Path)
    (next : OverrideSet.Path) : OverrideSet.Path :=
  match prior with
  | none => next
  | some p => (t.specific p next).getD p

/-- Recompute incoming scopes in inventory order. Paths may become less
    specific when siblings meet. Reject nonconvergence explicitly. -/
def paths (tree : Tree) (t : OverrideSet.Table) (start : OverrideSet.Path)
    (forward : Bool) : Except Error Paths := do
  let mut known : Paths := ({} : Paths).insert "" start
  let links := tree.all.filter (·.isLink)
  for _ in [:tree.nodes.size * (t.rules.length + 1) + 1] do
    let mut changed := false
    for n in tree.all do
      if n.isRoot then continue
      let mut path := none
      for e in tree.edgesIn n.location do
        let some scope := known[e.src]? | continue
        path := some (combine t path (← t.edgeRule scope e.toDependency))
      for link in links do
        if link.target != n.location then continue
        let some scope := known[link.location]? | continue
        if forward || (← touches tree t scope n.location) then
          path := some (combine t path scope)
      if let some p := path then
        if known[n.location]? != some p then
          known := known.insert n.location p
          changed := true
    if !changed then return known
  throw ⟨"EOVERRIDE", "Override propagation did not converge"⟩

def overridden (tree : Tree) (t : OverrideSet.Table) (known : Paths) (n : Node) :
    Except Error Bool := do
  let some p := known[n.location]? | return false
  if !(t.get? p).any (·.name == n.name) then return false
  for e in tree.edgesIn n.location do
    let some scope := known[e.src]? | continue
    let selected ← t.edgeRule scope e.toDependency
    if selected != scope && (t.get? selected).any (fun r => r.name == n.name && r.value == .str n.version) then
      return true
  return false

def selectedSpec : Option OverrideSet.Rule → Except Error String
  | none => .ok "*"
  | some r => match r.value with
    | .str value => .ok value
    | _ => .error ⟨"", "this.overrides.value.startsWith is not a function"⟩

def bind (tree : Tree) (t : OverrideSet.Table) (root : Json) (known : Paths)
    (n : Node) (e : Edge) (direct : Bool) : Except Error Edge := do
  let raw := {e.toDependency with spec := e.rawSpec, original := none}
  let some scope := known[n.location]? | return tree.bind n raw
  let selected ← t.edgeRule scope raw
  let rule := (t.get? selected).filter (·.name == e.name)
  let value ← selectedSpec rule
  let d ← protect direct raw (← effective root n.pkg raw value)
  let selector := rule.map (·.selector)
  let edge := {tree.bind n d with overridePath := some selected, selector}
  let some child := edge.dest.bind tree.node? | return edge
  let o := n.origin tree.opts tree.lock
  let o := if rule.isSome then {o with ctx.base := t.ctx.base, resolved := ""} else o
  let bundled := (Bundle.bundler tree child.location).any (!·.isEmpty)
  let v := RegistryAlias.check tree.opts n d child (d.constrained o child.candidate selector bundled)
  let problem := d.problem n.isTop (child.parent == some n.location) (some v)
  let conflict := !child.deps.isEmpty && known[child.location]?.any (t.conflict selected)
  return {edge with problem := problem <|> (if conflict then some .invalid else none), errors := v.errors}

/-- A virtual root inherits the project of its sourceReference. Its
    ordinary children see the virtual root itself as their root package.
    For a real tree all edges use the project package. -/
def referencePackage (root : Json) (virtual : Option Json) (isRoot : Bool) : Json :=
  if isRoot then root else virtual.getD root

def applyTable (tree : Tree) (t : OverrideSet.Table) (root : Json)
    (start : OverrideSet.Path := []) (direct := true) (forward := false)
    (virtual : Option Json := none) : Except Error Tree := do
  let known ← paths tree t start forward
  let mut nodes := tree.nodes
  let mut outgoing := tree.outgoing
  for n in tree.all do
    let edges ← (tree.edgesOut n.location).mapM fun e =>
      bind tree t (referencePackage root virtual n.isRoot) known n e (direct && n.isRoot)
    let marked ← overridden tree t known n
    nodes := nodes.insert n.location {
      n with deps := edges.map Edge.toDependency, overridePath := known[n.location]?, overridden := marked}
    outgoing := outgoing.insert n.location edges
  let incoming := Tree.reverseEdges tree.toIndex outgoing
  return {tree with nodes, outgoing, incoming, appendState := none}

def applyProject (tree : Tree) (forward : Bool) : Except Error Tree := do
  let some root := tree.node? "" | throw ⟨"", "missing graph root"⟩
  let rules := root.pkg.get "overrides"
  if !OverrideSet.hasKeys rules then return tree
  let t ← OverrideSet.compile ⟨tree.opts.root, tree.opts.home⟩ rules
  applyTable tree t root.pkg [] true forward

def applyRoot (tree : Tree) : Except Error Tree := applyProject tree false

end Vnpm.Graph.Overrides
