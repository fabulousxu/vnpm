import Vnpm.CLI.InstallScriptsLog
import Vnpm.Lifecycle.Reify
import Vnpm.Runtime.Review

namespace Vnpm.Lifecycle.AllowScripts

/-- Validation preserves every accepted key and value in order. Each
    rejection contributes its own source-qualified diagnostic, even if
    some earlier policy key or diagnostic was identical. -/
theorem validate_order (ctx : Package.Spec.Context) (label : String) (fields : Json.Fields) :
    (validate ctx label fields).entries = fields.filter (fun p => (rejection ctx p.1).isNone) ∧
    (validate ctx label fields).warnings =
      fields.filterMap (fun p => (rejection ctx p.1).map (label ++ ": " ++ ·)) := by
  induction fields with
  | nil => exact ⟨rfl,rfl⟩
  | cons p xs ih =>
    rcases p with ⟨key,value⟩
    cases h : rejection ctx key <;> simp [validate] at ih <;> simp [validate,h,ih]

end Vnpm.Lifecycle.AllowScripts

namespace Vnpm.CLI.InstallScriptsLog

open Graph Config

/-- The warning stream is unchanged by removing all inventory entries
    other than non-root workspaces carrying the field. Missing package
    names are rendered using the graph node name. -/
theorem workspace_inventory (cfg : Layers) (nodes : List Node) :
    String.join (nodes.map (workspace cfg)) =
      String.join ((nodes.filter (fun n =>
        n.workspace && !n.isRoot && (n.pkg.get? "allowScripts").isSome)).map (fun n =>
        let name := if n.packageName.isEmpty then n.name else n.packageName
        Install.Command.warning cfg "install-scripts" ("allowScripts in workspace " ++ name ++
          " (" ++ n.path ++ ") is ignored. Move the field to the project root package.json."))) := by
  induction nodes with
  | nil => rfl
  | cons n ns ih =>
    cases h : n.workspace <;> cases r : n.isRoot <;> cases f : n.pkg.get? "allowScripts" <;>
      simp [workspace,h,r,f] at ih ⊢ <;> exact ih

end Vnpm.CLI.InstallScriptsLog

namespace Vnpm.Lifecycle.ScriptIdentity

open Graph

/-- The index used for policy decisions preserves precisely the incoming
    links visible in the actual graph inventory, in traversal order. -/
theorem subject_incoming (t : Tree) (n : Node) :
    (subject t (linkIndex t) n).links =
      (t.all.filter (fun src => src.link == some n.location)).map (inbound t) := by
  unfold subject linkIndex
  simp only
  induction t.all with
  | nil => simp
  | cons src ns ih =>
    cases h : src.link with
    | none => simpa [h]
    | some target =>
      by_cases eq : target = n.location
      · subst target
        simp [h, ih]
      · simp [h, eq, Std.HashMap.getElem?_insert, ih]

end Vnpm.Lifecycle.ScriptIdentity

namespace Vnpm.Lifecycle.Review

open Graph ScriptIdentity

/-- Strict ideal-tree preflight has the same policy test as actual-tree
    preflight. It excludes inert nodes and exactly those extraneous tops
    without any incoming link. Neither a missing parent nor an extraneous
    flag alone permits skipping a live target. -/
theorem pending_ideal_actual (a : Reify.Access) (cfg : Config.Layers) (t : Tree)
    (n : Node) (inert : Locations) :
    pending (a.options cfg inert) t n (subject t (linkIndex t) n) = true ↔
      pending (Runtime.Review.options cfg a.grants) t n (subject t (linkIndex t) n) = true ∧
      inert.contains n.location = false ∧
      ((t.flagsAt n.location).extraneous = false ∨ n.parent.isSome = true ∨
        ∃ src ∈ t.all, src.link = some n.location) := by
  simp [pending, enabled, candidate, included, Reify.Access.options, Runtime.Review.options,
    subject_incoming]
  grind

end Vnpm.Lifecycle.Review
