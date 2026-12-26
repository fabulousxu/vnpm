import Vnpm.Proofs.Review
import Vnpm.Lifecycle.Reify
import Vnpm.Commands.InstallScripts

namespace Vnpm.Lifecycle.Review

open Graph ScriptIdentity

/-- Post-install reporting excludes a disconnected extraneous package
    only if it has neither an installing parent nor an incoming link.
    The ordinary exclusions for workspaces, bundles and links still apply. -/
theorem report_candidates (access : Reify.Access) (cfg : Config.Layers)
    (tree : Tree) (node : Node) (s : Subject) (inert : Locations) :
    candidate (access.options cfg inert) tree node s = true ↔
      node.isRoot = false ∧ node.workspace = false ∧ node.isLink = false ∧
      s.bundled = false ∧ node.location ∉ inert ∧
      ((tree.flagsAt node.location).extraneous = false ∨
        node.parent.isSome = true ∨ s.links ≠ []) := by
  simp [Reify.Access.options, candidate, included]
  grind

/-- Once a tree is committed, toggling only the strict CLI flag produces
    the same advisory operation. Strict preflight can still reject a tree. -/
theorem report_strict_independent (access : Reify.Access) (cfg : Config.Layers) (tree : Tree) :
    let cli := cfg.atSource .cli
    let mode := fun value => cfg.set .cli {cli with
      bindings := ("strict-allow-scripts",.flag value) :: cli.bindings}
    Runtime.Review.collect tree (access.options (mode true)) =
      Runtime.Review.collect tree (access.options (mode false)) := by
  rfl

/-- An unreadable manifest on disk is not evidence of a different
    version. The advisory still exposes the implicit native build. -/
theorem malformed_native (pkg : Json) (registry : Bool)
    (native : considerGyp pkg = true) (empty : explicit pkg registry = []) :
    enumerate pkg registry true .unreadable = [("install",.str "node-gyp rebuild")] := by
  simp [enumerate, sameVersion, native, empty]

/-- Missing, null and empty object policies all classify to two empty
    lists, irrespective of which packages have scripts. -/
theorem empty_policy (ctx : Package.Spec.Context) (entries : List Entry) (doc : Package.Document)
    (empty : doc.content.get? "allowScripts" ∈ [none, some .null, some (.obj [])]) :
    prune ctx entries (InstallScripts.existing doc) = ([],[]) := by
  simp only [List.mem_cons, List.not_mem_nil, or_false] at empty
  rcases empty with h | h | h <;> simp [InstallScripts.existing, Json.get, h, prune]

/-- Pruning an active singleton policy also leaves the removal list empty. -/
theorem active_singleton (ctx : Package.Spec.Context) (entries : List Entry)
    (key : String) (value : Json) (entry : Entry) (found : entry ∈ entries)
    (matched : matchesKey entry.identity key (value == .bool false)) (live : entry.scripts ≠ []) :
    prune ctx entries [(key,value)] = ([(key,value)],[]) := by
  have keep := live_preserved (ctx := ctx) (policy := [(key,value)]) (by simp) found matched live
  have why := ((retained ctx entries [(key,value)] key value).mp keep).2
  simp [prune, why]

end Vnpm.Lifecycle.Review
